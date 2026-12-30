class_name WorshipBuildingsBuilder
extends RefCounted
## Akun 05 - 10 rumah ibadah (5 jenis x 2), statis dan ringan.
## Lokal: lantai dasar y = 0, pintu depan menghadap +Z.

const V609 := preload("res://scripts/visuals/v6_09_landmarks.gd")
# v6_09-patched
const FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
const BIOME_PATH: String = "res://scripts/world/biome_layout.gd"
const GROUND_Y: float = 2.0
const PLINTH_DEPTH: float = 2.5
const CITY_LIMIT: float = 330.0
const VIS_END: float = 175.0
const VIS_MARGIN: float = 10.0

const FALLBACK_SITES: Array = [
	{"type": "masjid", "pos": Vector2(-200.0, -200.0), "zone": "city"},
	{"type": "masjid", "pos": Vector2(120.0, 640.0), "zone": "village_south"},
	{"type": "gereja", "pos": Vector2(200.0, -200.0), "zone": "city"},
	{"type": "gereja", "pos": Vector2(-620.0, -80.0), "zone": "village_west"},
	{"type": "kelenteng", "pos": Vector2(-200.0, 200.0), "zone": "city"},
	{"type": "kelenteng", "pos": Vector2(460.0, -340.0), "zone": "village_east"},
	{"type": "vihara", "pos": Vector2(200.0, 200.0), "zone": "city"},
	{"type": "vihara", "pos": Vector2(-180.0, -560.0), "zone": "village_north"},
	{"type": "pura", "pos": Vector2(40.0, -280.0), "zone": "city"},
	{"type": "pura", "pos": Vector2(360.0, 680.0), "zone": "village_southeast"},
]

# Ukuran tapak (lebar x, dalam z); semua muat dalam radius bersih 24 m.
const FOOTPRINTS: Dictionary = {
	"masjid": Vector2(28.0, 30.0),
	"gereja": Vector2(22.0, 32.0),
	"kelenteng": Vector2(26.0, 28.0),
	"vihara": Vector2(30.0, 28.0),
	"pura": Vector2(26.0, 30.0),
}


class MeshData:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()

	# Urutan vertex diatur otomatis agar sisi depan menghadap "outward".
	func tri(a: Vector3, b: Vector3, c: Vector3, outward: Vector3, color: Color) -> void:
		var n: Vector3 = (c - a).cross(b - a)
		if n.length_squared() < 0.0000001:
			return
		var p1: Vector3 = b
		var p2: Vector3 = c
		if n.dot(outward) < 0.0:
			p1 = c
			p2 = b
			n = -n
		n = n.normalized()
		for p: Vector3 in [a, p1, p2]:
			verts.append(p)
			normals.append(n)
			# Fake AO: gelap di kaki bangunan.
			var shade: float = lerpf(0.72, 1.0, clampf(p.y / 1.6, 0.0, 1.0))
			colors.append(Color(color.r * shade, color.g * shade, color.b * shade, color.a))

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3, color: Color) -> void:
		tri(a, b, c, outward, color)
		tri(a, c, d, outward, color)


var _body: MeshData
var _deco: MeshData
var _glow: MeshData
var _static: StaticBody3D
var _mat_solid: StandardMaterial3D
var _mat_glow: StandardMaterial3D


func build(world_seed: int, terrain: Object) -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = "WorshipBuildings"
	var flags: GDScript = _load_script(FLAGS_PATH)
	var sites: Array = FALLBACK_SITES
	if flags != null:
		var consts: Dictionary = flags.get_script_constant_map()
		var enabled: Variant = consts.get("ENABLE_WORSHIP_BUILDINGS", true)
		if not bool(enabled):
			return root
		var listed: Variant = consts.get("WORSHIP_SITES", null)
		if listed is Array and not (listed as Array).is_empty():
			sites = listed
	_make_materials()
	var biome: GDScript = _load_script(BIOME_PATH)
	var index: int = 0
	for item: Variant in sites:
		if not (item is Dictionary):
			continue
		var site: Dictionary = item
		var kind: String = str(site.get("type", ""))
		if not FOOTPRINTS.has(kind):
			continue
		index += 1
		root.add_child(_build_site(index, kind, site, world_seed, terrain, biome))
	return root


func _load_script(path: String) -> GDScript:
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res is GDScript and (res as GDScript).can_instantiate():
		return res as GDScript
	return null


func _make_materials() -> void:
	_mat_solid = V609.surface_mat("concrete", 0.82, 0.4)
	_mat_glow = StandardMaterial3D.new()
	_mat_glow.vertex_color_use_as_albedo = true
	_mat_glow.vertex_color_is_srgb = true
	_mat_glow.emission_enabled = true
	_mat_glow.emission = Color(1.0, 0.25, 0.1)
	_mat_glow.emission_energy_multiplier = 0.55


func _build_site(index: int, kind: String, site: Dictionary, world_seed: int, terrain: Object, biome: GDScript) -> Node3D:
	var raw_pos: Variant = site.get("pos", Vector2.ZERO)
	var pos: Vector2 = raw_pos
	var zone: String = str(site.get("zone", "city"))
	var yaw: float = _facing_yaw(pos, zone, biome)
	var size: Vector2 = FOOTPRINTS[kind]

	# Lantai mengikuti titik tertinggi, pondasi turun sampai di bawah titik terendah.
	var high: float = -INF
	var low: float = INF
	for ix in range(5):
		for iz in range(5):
			var local: Vector3 = Vector3((float(ix) / 4.0 - 0.5) * size.x, 0.0, (float(iz) / 4.0 - 0.5) * size.y)
			var world: Vector3 = local.rotated(Vector3.UP, yaw)
			var h: float = _height(terrain, pos.x + world.x, pos.y + world.z, world_seed)
			high = maxf(high, h)
			low = minf(low, h)

	var node: Node3D = Node3D.new()
	node.name = "%s_%02d" % [kind.capitalize(), index]
	node.position = Vector3(pos.x, high, pos.y)
	node.rotation.y = yaw

	_body = MeshData.new()
	_deco = MeshData.new()
	_glow = MeshData.new()
	_static = StaticBody3D.new()
	_static.name = "Collision"
	_static.collision_layer = 1
	_static.collision_mask = 0

	var bottom: float = low - high - PLINTH_DEPTH
	_solid(Vector3(0.0, bottom, 0.0), Vector3(size.x, 0.4 - bottom, size.y), _plinth_color(kind))

	match kind:
		"masjid":
			_masjid(index % 2 == 0)
		"gereja":
			_gereja()
		"kelenteng":
			_kelenteng()
		"vihara":
			_vihara()
		"pura":
			_pura()

	_add_mesh(node, "Badan", _body, null, true)
	_add_mesh(node, "Ornamen", _deco, _glow, false)
	node.add_child(_static)
	return node


func _height(terrain: Object, x: float, z: float, world_seed: int) -> float:
	if terrain != null and terrain.has_method("sample_height"):
		var h: Variant = terrain.call("sample_height", x, z, world_seed)
		return float(h)
	return GROUND_Y


func _facing_yaw(pos: Vector2, zone: String, biome: GDScript) -> float:
	# Grid kota: hadap ke jalan di sisi pusat kota (utara/selatan).
	if zone == "city" and absf(pos.x) <= CITY_LIMIT and absf(pos.y) <= CITY_LIMIT:
		return 0.0 if pos.y < 0.0 else PI
	if biome != null:
		for step in range(1, 21):
			var radius: float = float(step) * 8.0
			for a in range(24):
				var angle: float = TAU * float(a) / 24.0
				var dir: Vector2 = Vector2(sin(angle), cos(angle))
				var probe: Vector2 = pos + dir * radius
				var info: Variant = biome.call("get_road_info", probe.x, probe.y)
				if info is Dictionary:
					var factor: Variant = (info as Dictionary).get("factor", 0.0)
					if float(factor) >= 0.99:
						return atan2(dir.x, dir.y)
	var to_city: Vector2 = -pos
	return atan2(to_city.x, to_city.y)


func _plinth_color(kind: String) -> Color:
	match kind:
		"masjid":
			return Color(0.82, 0.76, 0.62)
		"gereja", "kelenteng":
			return Color(0.50, 0.50, 0.50)
		"vihara":
			return Color(0.90, 0.86, 0.75)
	return Color(0.66, 0.30, 0.20)


func _add_mesh(parent: Node3D, node_name: String, solid: MeshData, glow: MeshData, shadow: bool) -> void:
	var mesh: ArrayMesh = ArrayMesh.new()
	_add_surface(mesh, solid, _mat_solid)
	if glow != null:
		_add_surface(mesh, glow, _mat_glow)
	if mesh.get_surface_count() == 0:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.visibility_range_end = VIS_END if shadow else 85.0
	mi.visibility_range_end_margin = VIS_MARGIN
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _add_surface(mesh: ArrayMesh, data: MeshData, mat: Material) -> void:
	if data.verts.is_empty():
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data.verts
	arrays[Mesh.ARRAY_NORMAL] = data.normals
	arrays[Mesh.ARRAY_COLOR] = data.colors
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


# ---------- Primitif ----------

# Limas terpancung persegi; base = pusat alas, a/b = ukuran alas/atas (x, z).
func _frustum(data: MeshData, base: Vector3, a: Vector2, b: Vector2, h: float, color: Color) -> void:
	var lo: Array[Vector3] = []
	var hi: Array[Vector3] = []
	for k: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]:
		lo.append(base + Vector3(k.x * a.x, 0.0, k.y * a.y))
		hi.append(base + Vector3(k.x * b.x, h, k.y * b.y))
	var center: Vector3 = base + Vector3(0.0, h * 0.5, 0.0)
	data.quad(lo[0], lo[1], lo[2], lo[3], Vector3.DOWN, color)
	data.quad(hi[0], hi[1], hi[2], hi[3], Vector3.UP, color)
	for i in range(4):
		var j: int = (i + 1) % 4
		var mid: Vector3 = (lo[i] + lo[j] + hi[i] + hi[j]) * 0.25
		data.quad(lo[i], lo[j], hi[j], hi[i], mid - center, color)


func _box(data: MeshData, base: Vector3, size: Vector3, color: Color) -> void:
	_frustum(data, base, Vector2(size.x, size.z), Vector2(size.x, size.z), size.y, color)


func _collide(base: Vector3, size: Vector3) -> void:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = base + Vector3(0.0, size.y * 0.5, 0.0)
	_static.add_child(col)


func _solid(base: Vector3, size: Vector3, color: Color) -> void:
	_box(_body, base, size, color)
	_collide(base, size)


# Benda putar; profile = daftar (radius, tinggi) dari bawah ke atas.
func _revolve(data: MeshData, base: Vector3, profile: Array[Vector2], sides: int, color: Color) -> void:
	var last: int = profile.size() - 1
	for s in range(sides):
		var a0: float = TAU * float(s) / float(sides)
		var a1: float = TAU * float(s + 1) / float(sides)
		var d0: Vector3 = Vector3(cos(a0), 0.0, sin(a0))
		var d1: Vector3 = Vector3(cos(a1), 0.0, sin(a1))
		var radial: Vector3 = (d0 + d1).normalized()
		for i in range(last):
			var p: Vector2 = profile[i]
			var q: Vector2 = profile[i + 1]
			var outward: Vector3 = radial * (q.y - p.y) + Vector3.UP * (p.x - q.x)
			data.quad(
				base + d0 * p.x + Vector3(0.0, p.y, 0.0), base + d1 * p.x + Vector3(0.0, p.y, 0.0),
				base + d1 * q.x + Vector3(0.0, q.y, 0.0), base + d0 * q.x + Vector3(0.0, q.y, 0.0),
				outward, color)
		var first: Vector2 = profile[0]
		var top: Vector2 = profile[last]
		var c0: Vector3 = base + Vector3(0.0, first.y, 0.0)
		var c1: Vector3 = base + Vector3(0.0, top.y, 0.0)
		data.tri(c0, c0 + d0 * first.x, c0 + d1 * first.x, Vector3.DOWN, color)
		data.tri(c1, c1 + d0 * top.x, c1 + d1 * top.x, Vector3.UP, color)


func _cyl(data: MeshData, base: Vector3, r: float, h: float, color: Color, sides: int = 10) -> void:
	var profile: Array[Vector2] = [Vector2(r, 0.0), Vector2(r, h)]
	_revolve(data, base, profile, sides, color)


# Poligon cembung pada bidang XY, ditebalkan pada sumbu Z (berpusat di z).
func _prism(data: MeshData, points: PackedVector2Array, z: float, depth: float, color: Color) -> void:
	var mid: Vector2 = Vector2.ZERO
	for p: Vector2 in points:
		mid += p
	mid /= float(points.size())
	var front: float = z + depth * 0.5
	var back: float = z - depth * 0.5
	for i in range(1, points.size() - 1):
		var a: Vector2 = points[0]
		var b: Vector2 = points[i]
		var c: Vector2 = points[i + 1]
		data.tri(Vector3(a.x, a.y, front), Vector3(b.x, b.y, front), Vector3(c.x, c.y, front), Vector3.BACK, color)
		data.tri(Vector3(a.x, a.y, back), Vector3(b.x, b.y, back), Vector3(c.x, c.y, back), Vector3.FORWARD, color)
	for i in range(points.size()):
		var p: Vector2 = points[i]
		var q: Vector2 = points[(i + 1) % points.size()]
		var out2: Vector2 = (p + q) * 0.5 - mid
		data.quad(Vector3(p.x, p.y, back), Vector3(q.x, q.y, back), Vector3(q.x, q.y, front), Vector3(p.x, p.y, front), Vector3(out2.x, out2.y, 0.0), color)


# Pintu/jendela lengkung menempel di dinding depan.
func _arch(x: float, y: float, w: float, h: float, z: float, color: Color) -> void:
	var r: float = w * 0.5
	var spring: float = y + h - r
	var points: PackedVector2Array = PackedVector2Array([Vector2(x - r, y), Vector2(x + r, y)])
	for i in range(9):
		var a: float = PI * float(i) / 8.0
		points.append(Vector2(x + cos(a) * r, spring + sin(a) * r))
	_prism(_deco, points, z, 0.16, color)


func _dome(data: MeshData, base: Vector3, r: float, color: Color) -> void:
	var profile: Array[Vector2] = [
		Vector2(r * 0.86, 0.0), Vector2(r * 1.06, r * 0.38), Vector2(r, r * 0.72),
		Vector2(r * 0.72, r * 1.08), Vector2(r * 0.34, r * 1.34), Vector2(r * 0.10, r * 1.56),
		Vector2(0.01, r * 1.72),
	]
	_revolve(data, base, profile, 14, color)


func _crescent(base: Vector3, r: float, color: Color) -> void:
	_cyl(_deco, base, r * 0.12, r * 1.2, color, 6)
	var c: Vector2 = Vector2(base.x, base.y + r * 2.0)
	for i in range(10):
		var t0: float = float(i) / 10.0
		var t1: float = float(i + 1) / 10.0
		var a0: float = deg_to_rad(130.0 + 280.0 * t0)
		var a1: float = deg_to_rad(130.0 + 280.0 * t1)
		var w0: float = r * (0.04 + 0.28 * sin(PI * t0))
		var w1: float = r * (0.04 + 0.28 * sin(PI * t1))
		var v0: Vector2 = Vector2(cos(a0), sin(a0))
		var v1: Vector2 = Vector2(cos(a1), sin(a1))
		_prism(_deco, PackedVector2Array([c + v0 * r, c + v1 * r, c + v1 * (r - w1), c + v0 * (r - w0)]), base.z, r * 0.14, color)


# ---------- Masjid ----------
func _masjid(blue: bool) -> void:
	var wall: Color = Color(0.95, 0.93, 0.85)
	var dome: Color = Color(0.10, 0.30, 0.62) if blue else Color(0.08, 0.60, 0.54)
	var gold: Color = Color(0.93, 0.73, 0.22)
	var dark: Color = Color(0.24, 0.17, 0.10)

	_solid(Vector3(-2.0, 0.4, -5.0), Vector3(17.0, 7.0, 15.0), wall)
	_box(_body, Vector3(-2.0, 7.4, -5.0), Vector3(17.8, 0.5, 15.8), dome)
	_cyl(_body, Vector3(-2.0, 7.9, -5.0), 4.6, 1.4, wall, 14)
	_dome(_body, Vector3(-2.0, 9.3, -5.0), 4.6, dome)
	_crescent(Vector3(-2.0, 17.1, -5.0), 0.9, gold)
	_collide(Vector3(-2.0, 7.9, -5.0), Vector3(8.0, 7.0, 8.0))
	for x: float in [-9.0, 5.0]:
		for z: float in [-11.0, 1.0]:
			_dome(_deco, Vector3(x, 7.9, z), 1.1, dome)

	# Serambi depan.
	for x: float in [-9.6, -5.8, 1.8, 5.6]:
		_cyl(_body, Vector3(x, 0.4, 6.0), 0.28, 4.0, wall, 8)
		_collide(Vector3(x, 0.4, 6.0), Vector3(0.56, 4.0, 0.56))
	_solid(Vector3(-2.0, 4.4, 4.4), Vector3(17.0, 0.5, 4.2), wall)
	_frustum(_body, Vector3(-2.0, 4.9, 4.4), Vector2(17.4, 4.6), Vector2(15.0, 2.0), 1.2, dome)

	_arch(-2.0, 0.4, 3.2, 4.0, 2.55, gold)
	_arch(-2.0, 0.4, 2.6, 3.6, 2.65, dark)
	for x: float in [-7.8, -5.2, 1.2, 3.8]:
		_arch(x, 1.6, 1.4, 2.6, 2.56, dome)

	# Menara dengan balkon.
	_cyl(_body, Vector3(10.5, 0.4, -4.0), 1.25, 15.0, wall)
	_collide(Vector3(10.5, 0.4, -4.0), Vector3(2.3, 18.0, 2.3))
	_cyl(_deco, Vector3(10.5, 12.0, -4.0), 2.0, 0.35, gold, 12)
	_cyl(_deco, Vector3(10.5, 12.35, -4.0), 1.75, 0.7, wall, 12)
	_cyl(_body, Vector3(10.5, 15.4, -4.0), 0.9, 2.2, wall)
	_dome(_body, Vector3(10.5, 17.6, -4.0), 1.2, dome)
	_crescent(Vector3(10.5, 19.6, -4.0), 0.45, gold)


# ---------- Gereja ----------
func _gereja() -> void:
	var wall: Color = Color(0.93, 0.89, 0.80)
	var brick: Color = Color(0.82, 0.75, 0.63)
	var roof: Color = Color(0.36, 0.27, 0.23)
	var gold: Color = Color(0.92, 0.72, 0.24)
	var glass: Color = Color(0.12, 0.28, 0.68)
	var wood: Color = Color(0.30, 0.17, 0.08)

	_solid(Vector3(0.0, 0.4, -4.0), Vector3(14.0, 7.5, 20.0), wall)
	_frustum(_body, Vector3(0.0, 7.9, -4.0), Vector2(15.4, 20.8), Vector2(0.2, 20.8), 6.5, roof)
	_prism(_body, PackedVector2Array([Vector2(-7.0, 7.9), Vector2(7.0, 7.9), Vector2(0.0, 13.8)]), 6.45, 0.2, wall)
	_collide(Vector3(0.0, 7.9, -4.0), Vector3(7.5, 3.5, 20.0))
	for y: float in [2.0, 3.6, 5.2]:
		_box(_deco, Vector3(0.0, y, -4.0), Vector3(14.08, 0.09, 20.08), brick)

	# Menara lonceng di depan.
	_solid(Vector3(0.0, 0.4, 8.0), Vector3(5.6, 15.0, 5.0), wall)
	_box(_body, Vector3(0.0, 15.4, 8.0), Vector3(6.2, 0.5, 5.6), brick)
	_frustum(_body, Vector3(0.0, 15.9, 8.0), Vector2(5.8, 5.2), Vector2(0.15, 0.15), 7.0, roof)
	_collide(Vector3(0.0, 15.4, 8.0), Vector3(3.0, 5.0, 2.8))
	_box(_deco, Vector3(0.0, 22.6, 8.0), Vector3(0.22, 2.4, 0.22), gold)
	_box(_deco, Vector3(0.0, 23.9, 8.0), Vector3(1.4, 0.22, 0.22), gold)
	_arch(0.0, 11.6, 1.8, 2.8, 10.55, wood)

	# Pintu lengkung ganda.
	_arch(0.0, 0.4, 3.6, 4.8, 10.55, brick)
	_arch(0.0, 0.4, 3.0, 4.4, 10.65, wood)
	_box(_deco, Vector3(0.0, 0.4, 10.76), Vector3(0.1, 4.3, 0.05), gold)
	_arch(0.0, 6.8, 2.2, 3.2, 10.55, gold)
	_arch(0.0, 7.0, 1.7, 2.8, 10.65, glass)

	# Jendela kaca patri samping dan depan.
	for z: float in [-11.0, -6.5, -2.0, 2.5]:
		for x: float in [-7.06, 7.06]:
			_box(_deco, Vector3(x, 1.9, z), Vector3(0.14, 4.4, 1.7), gold)
			_box(_deco, Vector3(x * 1.008, 2.1, z), Vector3(0.14, 4.0, 1.3), glass)
			_box(_deco, Vector3(x * 1.016, 4.2, z), Vector3(0.14, 0.14, 1.3), gold)
	for x: float in [-4.9, 4.9]:
		_arch(x, 1.8, 2.0, 4.4, 6.06, gold)
		_arch(x, 2.0, 1.6, 4.0, 6.16, glass)


# ---------- Kelenteng ----------
# Atap cekung bertahap dengan sudut terangkat.
func _pagoda_roof(base: Vector3, size: Vector2, h: float) -> void:
	var tile: Color = Color(0.20, 0.38, 0.28)
	var gold: Color = Color(0.96, 0.74, 0.18)
	_box(_body, base, Vector3(size.x, 0.25, size.y), gold)
	_frustum(_body, base + Vector3(0.0, 0.25, 0.0), size, size * Vector2(0.82, 0.72), h * 0.25, tile)
	_frustum(_body, base + Vector3(0.0, 0.25 + h * 0.25, 0.0), size * Vector2(0.82, 0.72), size * Vector2(0.70, 0.42), h * 0.30, tile)
	_frustum(_body, base + Vector3(0.0, 0.25 + h * 0.55, 0.0), size * Vector2(0.70, 0.42), Vector2(size.x * 0.64, 0.3), h * 0.45, tile)
	var ridge: float = base.y + 0.25 + h
	_box(_deco, Vector3(base.x, ridge, base.z), Vector3(size.x * 0.64, 0.35, 0.4), gold)
	for sx: float in [-1.0, 1.0]:
		var end_x: float = base.x + sx * size.x * 0.32
		_frustum(_deco, Vector3(end_x, ridge + 0.3, base.z), Vector2(0.9, 0.4), Vector2(0.2, 0.2), 0.7, gold)
		_frustum(_deco, Vector3(end_x + sx * 0.45, ridge + 0.85, base.z), Vector2(0.45, 0.3), Vector2(0.08, 0.08), 0.55, gold)
		for sz: float in [-1.0, 1.0]:
			var tip: Vector3 = base + Vector3(sx * size.x * 0.5, 0.2, sz * size.y * 0.5)
			_frustum(_deco, tip, Vector2(1.1, 1.1), Vector2(0.6, 0.6), 0.55, gold)
			_frustum(_deco, tip + Vector3(sx * 0.4, 0.5, sz * 0.4), Vector2(0.6, 0.6), Vector2(0.1, 0.1), 0.7, gold)


func _lantern(pos: Vector3) -> void:
	var profile: Array[Vector2] = [Vector2(0.22, 0.0), Vector2(0.50, 0.25), Vector2(0.52, 0.55), Vector2(0.22, 0.85)]
	_revolve(_glow, pos, profile, 8, Color(0.90, 0.10, 0.06))
	_cyl(_deco, pos + Vector3(0.0, 0.85, 0.0), 0.08, 0.45, Color(0.96, 0.74, 0.18), 5)


func _kelenteng() -> void:
	var red: Color = Color(0.80, 0.15, 0.08)
	var gold: Color = Color(0.96, 0.74, 0.18)
	var stone: Color = Color(0.56, 0.56, 0.55)

	# Teras tinggi dan tangga.
	_solid(Vector3(0.0, 0.4, -3.0), Vector3(20.0, 1.4, 17.0), stone)
	for i in range(4):
		_solid(Vector3(0.0, 0.4, 7.4 - float(i) * 0.6), Vector3(5.0, 0.35 * float(i + 1), 0.6), stone)

	_solid(Vector3(0.0, 1.8, -5.0), Vector3(15.0, 5.0, 10.0), red)
	for x: float in [-8.0, -3.0, 3.0, 8.0]:
		_cyl(_body, Vector3(x, 1.8, 2.6), 0.34, 5.0, red, 10)
		_collide(Vector3(x, 1.8, 2.6), Vector3(0.68, 5.0, 0.68))
	_pagoda_roof(Vector3(0.0, 6.8, -2.6), Vector2(20.0, 15.0), 2.8)
	_solid(Vector3(0.0, 8.0, -4.0), Vector3(9.0, 3.6, 6.0), red)
	_pagoda_roof(Vector3(0.0, 11.6, -4.0), Vector2(13.0, 9.5), 2.6)

	_box(_deco, Vector3(0.0, 1.8, 0.06), Vector3(3.6, 3.8, 0.12), gold)
	_box(_deco, Vector3(0.0, 1.8, 0.14), Vector3(3.0, 3.4, 0.12), Color(0.35, 0.05, 0.04))
	_box(_deco, Vector3(0.0, 5.7, 2.95), Vector3(4.0, 0.8, 0.15), gold)
	for x: float in [-5.5, 5.5]:
		_arch(x, 3.0, 2.0, 2.6, 0.08, gold)
	for x: float in [-6.6, -4.6, -1.6, 1.6, 4.6, 6.6]:
		_lantern(Vector3(x, 4.9, 3.6))

	# Gerbang kecil dan pagar rendah.
	for x: float in [-4.0, 4.0]:
		_solid(Vector3(x, 0.4, 11.5), Vector3(0.9, 4.4, 0.9), red)
	_box(_body, Vector3(0.0, 4.2, 11.5), Vector3(9.4, 0.6, 0.6), red)
	_pagoda_roof(Vector3(0.0, 4.8, 11.5), Vector2(10.4, 2.2), 0.9)
	for x: float in [-12.6, 12.6]:
		_solid(Vector3(x, 0.4, 0.0), Vector3(0.4, 1.0, 27.0), stone)
	for x: float in [-8.6, 8.6]:
		_solid(Vector3(x, 0.4, 13.5), Vector3(8.4, 1.0, 0.4), stone)
	_solid(Vector3(0.0, 0.4, -13.5), Vector3(25.6, 1.0, 0.4), stone)


# ---------- Vihara ----------
func _vihara() -> void:
	var cream: Color = Color(0.91, 0.82, 0.62)
	var brown: Color = Color(0.48, 0.28, 0.14)
	var terra: Color = Color(0.74, 0.34, 0.16)
	var gold: Color = Color(0.95, 0.74, 0.20)
	var white: Color = Color(0.96, 0.95, 0.90)

	_solid(Vector3(-4.0, 0.4, -3.0), Vector3(19.0, 0.6, 19.0), white)
	_solid(Vector3(-4.0, 1.0, -4.0), Vector3(17.0, 0.6, 15.0), cream)
	_solid(Vector3(-4.0, 0.4, 7.0), Vector3(6.0, 0.3, 1.2), white)
	_solid(Vector3(-4.0, 1.6, -5.0), Vector3(14.0, 5.0, 11.0), cream)
	for x: float in [-10.4, -6.6, -1.4, 2.4]:
		_box(_body, Vector3(x, 1.6, 1.1), Vector3(0.6, 5.0, 0.6), brown)

	# Atap bertingkat emas-terakota.
	var tiers: Array[Vector3] = [Vector3(17.5, 6.6, 14.5), Vector3(13.0, 8.9, 10.5), Vector3(8.5, 11.2, 7.0)]
	for t: Vector3 in tiers:
		_box(_body, Vector3(-4.0, t.y, -5.0), Vector3(t.x, 0.3, t.z), gold)
		_frustum(_body, Vector3(-4.0, t.y + 0.3, -5.0), Vector2(t.x - 0.4, t.z - 0.4), Vector2(t.x * 0.55, t.z * 0.45), 2.0, terra)
		for sx: float in [-0.5, 0.5]:
			for sz: float in [-0.5, 0.5]:
				_frustum(_deco, Vector3(-4.0 + sx * t.x, t.y + 0.2, -5.0 + sz * t.z), Vector2(0.6, 0.6), Vector2(0.08, 0.08), 1.0, gold)
	_frustum(_deco, Vector3(-4.0, 13.5, -5.0), Vector2(1.4, 1.4), Vector2(0.1, 0.1), 2.6, gold)
	_collide(Vector3(-4.0, 6.6, -5.0), Vector3(10.0, 5.0, 8.0))

	_box(_deco, Vector3(-4.0, 1.6, 0.56), Vector3(3.6, 4.0, 0.12), gold)
	_box(_deco, Vector3(-4.0, 1.6, 0.64), Vector3(3.0, 3.6, 0.12), brown)
	for x: float in [-8.6, 0.6]:
		_box(_deco, Vector3(x, 2.8, 0.56), Vector3(2.0, 2.4, 0.12), gold)
		_box(_deco, Vector3(x, 3.0, 0.64), Vector3(1.6, 2.0, 0.12), brown)

	# Stupa: dasar, padma, lonceng, harmika, chattra.
	var s: Vector3 = Vector3(10.0, 0.4, 0.0)
	_solid(s, Vector3(7.0, 0.8, 7.0), white)
	_box(_body, s + Vector3(0.0, 0.8, 0.0), Vector3(5.6, 0.7, 5.6), white)
	var padma: Array[Vector2] = [Vector2(2.0, 0.0), Vector2(2.6, 0.5), Vector2(2.3, 0.7)]
	_revolve(_body, s + Vector3(0.0, 1.5, 0.0), padma, 16, gold)
	var bell: Array[Vector2] = [Vector2(2.3, 0.0), Vector2(2.0, 0.4), Vector2(1.9, 2.0), Vector2(1.5, 2.8), Vector2(0.7, 3.3)]
	_revolve(_body, s + Vector3(0.0, 2.2, 0.0), bell, 16, white)
	_box(_body, s + Vector3(0.0, 5.5, 0.0), Vector3(1.5, 0.9, 1.5), gold)
	_cyl(_deco, s + Vector3(0.0, 6.4, 0.0), 0.12, 3.0, gold, 6)
	for i in range(3):
		_cyl(_deco, s + Vector3(0.0, 6.9 + float(i) * 0.75, 0.0), 1.1 - float(i) * 0.3, 0.16, gold, 14)
	_collide(s + Vector3(0.0, 1.5, 0.0), Vector3(4.0, 5.0, 4.0))

	# Stupika di empat sudut dasar stupa.
	var mini_bell: Array[Vector2] = [Vector2(0.55, 0.0), Vector2(0.48, 0.55), Vector2(0.2, 0.85), Vector2(0.05, 1.45)]
	for sx: float in [-2.8, 2.8]:
		for sz: float in [-2.8, 2.8]:
			_revolve(_deco, s + Vector3(sx, 0.8, sz), mini_bell, 8, white)

	# Lentera batu.
	var stone: Color = Color(0.58, 0.57, 0.53)
	for p: Vector2 in [Vector2(-9.0, 10.0), Vector2(1.0, 10.0), Vector2(10.0, 7.0), Vector2(10.0, -8.0)]:
		_box(_deco, Vector3(p.x, 0.4, p.y), Vector3(0.8, 0.3, 0.8), stone)
		_cyl(_deco, Vector3(p.x, 0.7, p.y), 0.18, 1.1, stone, 6)
		_box(_deco, Vector3(p.x, 1.8, p.y), Vector3(0.6, 0.5, 0.6), gold)
		_frustum(_deco, Vector3(p.x, 2.3, p.y), Vector2(1.1, 1.1), Vector2(0.1, 0.1), 0.55, stone)


# ---------- Pura ----------
# Separuh candi bentar; side = -1 kiri, 1 kanan. Sisi dalam rata.
func _bentar_half(side: float, z: float) -> void:
	var brick: Color = Color(0.70, 0.28, 0.17)
	var stone: Color = Color(0.62, 0.60, 0.55)
	var inner: float = 1.6
	var widths: Array[float] = [3.6, 3.0, 2.4, 1.8, 1.2, 0.7]
	var y: float = 0.4
	for i in range(widths.size()):
		var w: float = widths[i]
		var h: float = 1.5 if i == 0 else 1.0
		var x: float = side * (inner + w * 0.5)
		_box(_body, Vector3(x, y, z), Vector3(w, h, 1.8 - float(i) * 0.18), brick)
		y += h
		_box(_deco, Vector3(x, y, z), Vector3(w + 0.1, 0.18, 2.0 - float(i) * 0.18), stone)
		_frustum(_deco, Vector3(side * (inner + w - 0.2), y + 0.18, z), Vector2(0.4, 0.6), Vector2(0.06, 0.1), 0.6, stone)
		y += 0.18
	_frustum(_body, Vector3(side * (inner + 0.3), y, z), Vector2(0.6, 0.6), Vector2(0.05, 0.05), 1.0, stone)
	_collide(Vector3(side * (inner + 1.8), 0.4, z), Vector3(3.6, 5.0, 1.8))


func _pura() -> void:
	var brick: Color = Color(0.68, 0.29, 0.18)
	var stone: Color = Color(0.60, 0.58, 0.53)
	var ijuk: Color = Color(0.09, 0.08, 0.07)
	var wood: Color = Color(0.40, 0.20, 0.09)
	var gold: Color = Color(0.90, 0.68, 0.20)

	# Penyengker: tembok keliling dengan celah gapura.
	var walls: Array = [
		[Vector3(-12.4, 0.4, 0.0), Vector3(0.6, 1.8, 28.8)],
		[Vector3(12.4, 0.4, 0.0), Vector3(0.6, 1.8, 28.8)],
		[Vector3(0.0, 0.4, -14.1), Vector3(24.2, 1.8, 0.6)],
		[Vector3(-8.65, 0.4, 13.5), Vector3(6.9, 1.8, 0.6)],
		[Vector3(8.65, 0.4, 13.5), Vector3(6.9, 1.8, 0.6)],
	]
	for entry: Array in walls:
		var base: Vector3 = entry[0]
		var size: Vector3 = entry[1]
		_solid(base, size, brick)
		_box(_deco, base + Vector3(0.0, size.y, 0.0), Vector3(size.x + 0.2, 0.22, size.z + 0.2), stone)
	_bentar_half(-1.0, 13.5)
	_bentar_half(1.0, 13.5)

	# Meru tumpang lima.
	var m: Vector3 = Vector3(4.0, 0.4, -5.0)
	_solid(m, Vector3(7.0, 1.2, 7.0), stone)
	_solid(m + Vector3(0.0, 1.2, 0.0), Vector3(5.4, 1.0, 5.4), brick)
	_box(_body, m + Vector3(0.0, 2.2, 0.0), Vector3(3.2, 2.8, 3.2), wood)
	_box(_deco, m + Vector3(0.0, 2.2, 1.62), Vector3(1.2, 2.0, 0.08), gold)
	var y: float = m.y + 5.0
	for i in range(5):
		var w: float = 7.6 - float(i) * 1.15
		_box(_body, Vector3(m.x, y, m.z), Vector3(w, 0.22, w), ijuk)
		_frustum(_body, Vector3(m.x, y + 0.22, m.z), Vector2(w, w), Vector2(w * 0.4, w * 0.4), 1.15, ijuk)
		_box(_deco, Vector3(m.x, y + 1.37, m.z), Vector3(w * 0.32, 0.65, w * 0.32), wood)
		y += 2.02
	_frustum(_deco, Vector3(m.x, y, m.z), Vector2(0.8, 0.8), Vector2(0.1, 0.1), 1.3, gold)
	_collide(Vector3(m.x, 2.6, m.z), Vector3(4.6, 13.0, 4.6))

	# Padmasana di sudut belakang.
	var p: Vector3 = Vector3(-8.5, 0.4, -10.0)
	_solid(p, Vector3(3.8, 0.9, 3.8), stone)
	_solid(p + Vector3(0.0, 0.9, 0.0), Vector3(2.8, 1.0, 2.8), stone)
	_solid(p + Vector3(0.0, 1.9, 0.0), Vector3(1.8, 2.2, 1.8), stone)
	_box(_body, p + Vector3(0.0, 4.1, 0.0), Vector3(2.6, 0.4, 2.4), stone)
	_box(_body, p + Vector3(0.0, 4.5, -0.9), Vector3(1.8, 2.0, 0.4), stone)
	for x: float in [-1.0, 1.0]:
		_box(_deco, p + Vector3(x, 4.5, 0.0), Vector3(0.35, 0.8, 2.0), stone)
	_frustum(_deco, p + Vector3(0.0, 6.5, -0.9), Vector2(1.6, 0.4), Vector2(0.1, 0.1), 0.9, gold)
