extends RefCounted
## V6_08 - visual pangkalan militer. Idempotent, tekstur prosedural dibuat sekali.
## Semua posisi berupa fraksi dari Layout.MILITARY_RECT.

const Layout = preload("res://scripts/world/biome_layout.gd")
const ROOT_NAME: String = "V6_08_Military"
const GROUP_NAME: String = "v6_08_military"
const BASE_Y: float = 4.0
const FAR: float = 320.0

static var _tex: Dictionary = {}
static var _mat: Dictionary = {}
static var _unit: Dictionary = {}


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if not is_instance_valid(world_root):
		return
	if world_root.is_inside_tree():
		for old: Node in world_root.get_tree().get_nodes_in_group(GROUP_NAME):
			_drop(old)
	_drop(world_root.get_node_or_null(ROOT_NAME))

	var area: Rect2 = Layout.MILITARY_RECT
	var y: float = _ground(terrain, area.get_center(), world_seed)
	var root: Node3D = Node3D.new()
	root.name = ROOT_NAME
	root.add_to_group(GROUP_NAME)
	world_root.add_child(root)

	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	root.add_child(body)

	_build_pavement(root, area, y)
	var batch: Dictionary = {}
	for i in range(3):
		_hangar(batch, body, "hangar%d" % i, _at(area, 0.905, 0.29 + 0.21 * float(i), y))
	for i in range(2):
		_barrack(batch, body, "barak_utara", _at(area, 0.09, 0.23 + 0.12 * float(i), y))
		_barrack(batch, body, "barak_selatan", _at(area, 0.09, 0.64 + 0.12 * float(i), y))
	_tower(batch, body, _at(area, 0.87, 0.89, y))
	_radar(batch, body, _at(area, 0.10, 0.89, y))
	_fence(batch, area, y)
	_lights(batch, area, y)
	_flush(root, batch)


static func _drop(old: Node) -> void:
	if not is_instance_valid(old) or old.is_queued_for_deletion():
		return
	if old.get_parent() != null:
		old.get_parent().remove_child(old)
	old.queue_free()


static func _ground(terrain: Variant, p: Vector2, world_seed: int) -> float:
	var v: Variant = null
	if typeof(terrain) == TYPE_CALLABLE:
		var fn: Callable = terrain
		if fn.is_valid():
			v = fn.call(p.x, p.y)
	elif typeof(terrain) == TYPE_OBJECT and is_instance_valid(terrain) and terrain.has_method("sample_height"):
		v = terrain.call("sample_height", p.x, p.y, world_seed)
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return float(v)
	return BASE_Y


static func _at(area: Rect2, fx: float, fz: float, y: float) -> Vector3:
	return Vector3(area.position.x + area.size.x * fx, y, area.position.y + area.size.y * fz)


# ---------- Tekstur ----------

static func _to_texture(w: int, h: int, data: PackedByteArray) -> ImageTexture:
	var img: Image = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _put_px(data: PackedByteArray, i: int, r: float, g: float, b: float, a: float) -> void:
	data[i] = int(clampf(r, 0.0, 1.0) * 255.0)
	data[i + 1] = int(clampf(g, 0.0, 1.0) * 255.0)
	data[i + 2] = int(clampf(b, 0.0, 1.0) * 255.0)
	data[i + 3] = int(clampf(a, 0.0, 1.0) * 255.0)


static func _hash(x: int, y: int) -> float:
	return float(absi((x * 73856093) ^ (y * 19349663)) % 1000) / 1000.0


# Loreng + garis panel + paku keling; dikalikan dengan warna dasar material.
static func camo_texture() -> ImageTexture:
	if _tex.has("camo"):
		return _tex["camo"]
	var n: int = 256
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * n * 4)
	for y in range(n):
		var v: float = TAU * float(y) / float(n)
		for x in range(n):
			var u: float = TAU * float(x) / float(n)
			var blot: float = sin(2.0 * u + 1.7 * sin(3.0 * v)) + sin(3.0 * v + 1.3 * sin(2.0 * u + v))
			var c: float = 1.0
			if blot > 0.7:
				c = 0.72
			elif blot < -0.8:
				c = 0.86
			c += (_hash(x, y) - 0.5) * 0.08
			if x % 64 == 0 or y % 64 == 0:
				c *= 0.7
			elif (x % 64 == 5 or y % 64 == 5) and (x + y) % 12 < 2:
				c *= 1.25
			_put_px(data, (y * n + x) * 4, c, c, c, 1.0)
	var tex: ImageTexture = _to_texture(n, n, data)
	_tex["camo"] = tex
	return tex


static func _blob_texture() -> ImageTexture:
	if _tex.has("blob"):
		return _tex["blob"]
	var n: int = 64
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * n * 4)
	for y in range(n):
		for x in range(n):
			var p: Vector2 = Vector2(float(x) + 0.5, float(y) + 0.5) / float(n) * 2.0 - Vector2.ONE
			var a: float = 0.55 * (1.0 - smoothstep(0.35, 1.0, p.length()))
			_put_px(data, (y * n + x) * 4, 0.0, 0.0, 0.0, a)
	var tex: ImageTexture = _to_texture(n, n, data)
	_tex["blob"] = tex
	return tex


# Fake AO di bawah kendaraan.
static func ao_quad(w: float, l: float) -> MeshInstance3D:
	if not _mat.has("ao"):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_texture = _blob_texture()
		_mat["ao"] = m
	var quad: PlaneMesh = PlaneMesh.new()
	quad.size = Vector2(w, l)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "V6_08_AO"
	mi.mesh = quad
	mi.material_override = _mat["ao"]
	mi.position.y = 0.07
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 140.0
	return mi


# Beton: "runway" 512x128 bermarka, atau pelat apron 256x256 yang bisa diulang.
static func _concrete(runway: bool) -> StandardMaterial3D:
	var key: String = "runway" if runway else "apron"
	if _mat.has(key):
		return _mat[key]
	var w: int = 512 if runway else 256
	var h: int = 128 if runway else 256
	var albedo: PackedByteArray = PackedByteArray()
	var normal: PackedByteArray = PackedByteArray()
	var rough: PackedByteArray = PackedByteArray()
	albedo.resize(w * h * 4)
	normal.resize(w * h * 4)
	rough.resize(w * h * 4)
	for y in range(h):
		for x in range(w):
			var i: int = (y * w + x) * 4
			var grain: float = _hash(x, y) - 0.5
			var c: float = (0.30 if runway else 0.50) + grain * 0.07
			var r: float = 0.92 + grain * 0.1
			var nx: float = 0.5 + (_hash(x + 1, y) - _hash(x - 1, y)) * 0.12
			var ny: float = 0.5 + (_hash(x, y + 1) - _hash(x, y - 1)) * 0.12
			if x % 64 == 0 or y % 64 == 0:
				c *= 0.72
				nx = 0.38 if x % 64 == 0 else nx
				ny = 0.38 if y % 64 == 0 else ny
			if runway:
				var mid: int = absi(y - h / 2)
				var end_d: int = mini(x, w - 1 - x)
				var paint: bool = mid <= 1 and x % 40 < 24 and end_d > 60
				paint = paint or absi(mid - 56) <= 1
				paint = paint or (end_d > 26 and end_d < 52 and mid < 48 and mid % 10 < 5)
				var chevron: bool = end_d < 22 and (end_d + mid / 2) % 11 < 4
				var skid: bool = end_d > 56 and end_d < 150 and absi(mid - 14) < 5 and _hash(x / 9, y) > 0.3
				if skid:
					c *= 0.55
					r = 0.65
				if paint:
					c = 0.82 + grain * 0.1
					r = 0.7
				_put_px(albedo, i, c, c, c, 1.0)
				if chevron:
					_put_px(albedo, i, 0.85, 0.68, 0.12, 1.0)
			else:
				_put_px(albedo, i, c, c, c * 0.97, 1.0)
			_put_px(normal, i, nx, ny, 1.0, 1.0)
			_put_px(rough, i, r, r, r, 1.0)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_texture = _to_texture(w, h, albedo)
	mat.normal_enabled = true
	mat.normal_texture = _to_texture(w, h, normal)
	mat.roughness_texture = _to_texture(w, h, rough)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mat[key] = mat
	return mat


static func _slab(root: Node3D, center: Vector3, w: float, l: float, runway: bool) -> void:
	var quad: PlaneMesh = PlaneMesh.new()
	quad.size = Vector2(w, l)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = quad
	var mat: StandardMaterial3D = _concrete(runway)
	if not runway:
		mat = mat.duplicate() as StandardMaterial3D
		mat.uv1_scale = Vector3(w / 24.0, l / 24.0, 1.0)
	mi.material_override = mat
	mi.position = center
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 480.0
	root.add_child(mi)


static func _build_pavement(root: Node3D, area: Rect2, y: float) -> void:
	var s: Vector2 = area.size
	# Runway utara, apron selatan, taxiway timur penghubung hanggar.
	_slab(root, _at(area, 0.5, 0.08, y + 0.018), s.x * 0.66, s.y * 0.085, true)
	_slab(root, _at(area, 0.4736, 0.8913, y + 0.014), s.x * 0.5229, s.y * 0.1225, false)
	_slab(root, _at(area, 0.835, 0.50, y + 0.012), s.x * 0.035, s.y * 0.66, false)


# ---------- Batch MultiMesh ----------

static func _material(key: String) -> StandardMaterial3D:
	if _mat.has(key):
		return _mat[key]
	var tones: Dictionary = {
		"olive": Color(0.36, 0.40, 0.25), "tan": Color(0.62, 0.55, 0.38),
		"roof": Color(0.34, 0.37, 0.36), "dark": Color(0.10, 0.11, 0.12),
		"white": Color(0.80, 0.81, 0.78), "glass": Color(0.16, 0.34, 0.46),
		"steel": Color(0.45, 0.47, 0.48), "blue": Color(0.15, 0.45, 1.0),
		"amber": Color(1.0, 0.7, 0.15),
	}
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = tones[key]
	m.roughness = 0.82
	if key == "blue" or key == "amber":
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.emission_enabled = true
		m.emission = tones[key]
	elif key != "glass" and key != "dark":
		m.albedo_texture = camo_texture()
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE * 0.16
	_mat[key] = m
	return m


static func _unit_mesh(kind: String) -> Mesh:
	if _unit.has(kind):
		return _unit[kind]
	var out: Mesh
	if kind == "cyl":
		var c: CylinderMesh = CylinderMesh.new()
		c.top_radius = 0.5
		c.bottom_radius = 0.5
		c.height = 1.0
		c.radial_segments = 12
		c.rings = 0
		out = c
	elif kind == "ball":
		var sp: SphereMesh = SphereMesh.new()
		sp.radius = 0.5
		sp.height = 1.0
		sp.radial_segments = 12
		sp.rings = 6
		out = sp
	else:
		var b: BoxMesh = BoxMesh.new()
		b.size = Vector3.ONE
		out = b
	_unit[kind] = out
	return out


static func _add(batch: Dictionary, group: String, kind: String, mat_key: String, at: Vector3, dims: Vector3, rot: Vector3 = Vector3.ZERO) -> void:
	var key: String = group + "|" + kind + "|" + mat_key
	if not batch.has(key):
		batch[key] = []
	var list: Array = batch[key]
	list.append(Transform3D(Basis.from_euler(rot) * Basis.from_scale(dims), at))


static func _flush(root: Node3D, batch: Dictionary) -> void:
	for key: String in batch:
		var parts: PackedStringArray = key.split("|")
		var list: Array = batch[key]
		var center: Vector3 = Vector3.ZERO
		for xf: Transform3D in list:
			center += xf.origin / float(list.size())
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _unit_mesh(parts[1])
		mm.instance_count = list.size()
		for i in range(list.size()):
			var xf: Transform3D = list[i]
			xf.origin -= center
			mm.set_instance_transform(i, xf)
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = _material(parts[2])
		mmi.position = center
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = FAR
		root.add_child(mmi)


static func _solid(body: StaticBody3D, center: Vector3, dims: Vector3) -> void:
	var box: BoxShape3D = BoxShape3D.new()
	box.size = dims
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = box
	cs.position = center
	body.add_child(cs)


static func _shadow(batch_root: StaticBody3D, at: Vector3, w: float, l: float) -> void:
	var quad: MeshInstance3D = ao_quad(w, l)
	quad.position = at + Vector3(0.0, 0.05, 0.0)
	quad.visibility_range_end = FAR
	batch_root.add_child(quad)


# ---------- Bangunan ----------

static func _hangar(batch: Dictionary, body: StaticBody3D, g: String, p: Vector3) -> void:
	_add(batch, g, "box", "olive", p + Vector3(0, 4.0, 0), Vector3(34, 8, 30))
	_add(batch, g, "cyl", "roof", p + Vector3(0, 8.0, 0), Vector3(10, 34.6, 30.4), Vector3(0, 0, PI / 2))
	_add(batch, g, "box", "dark", p + Vector3(-17.1, 3.5, 0), Vector3(0.3, 7, 22))
	for i in range(5):
		_add(batch, g, "box", "steel", p + Vector3(-17.3, 3.5, -8.8 + 4.4 * float(i)), Vector3(0.2, 7, 0.3))
	_solid(body, p + Vector3(0, 5.5, 0), Vector3(34, 11, 30))
	_shadow(body, p, 44.0, 40.0)


static func _barrack(batch: Dictionary, body: StaticBody3D, g: String, p: Vector3) -> void:
	_add(batch, g, "box", "tan", p + Vector3(0, 2.0, 0), Vector3(24, 4, 10))
	for side: float in [-1.0, 1.0]:
		_add(batch, g, "box", "roof", p + Vector3(0, 4.9, side * 2.6), Vector3(25, 0.3, 6), Vector3(side * 0.34, 0, 0))
		for i in range(6):
			_add(batch, g, "box", "glass", p + Vector3(-9.5 + 3.8 * float(i), 2.2, side * 5.05), Vector3(1.6, 1.3, 0.12))
	_add(batch, g, "box", "dark", p + Vector3(12.05, 1.3, 0), Vector3(0.12, 2.6, 1.6))
	_solid(body, p + Vector3(0, 2.8, 0), Vector3(24, 5.6, 10))
	_shadow(body, p, 30.0, 16.0)


static func _tower(batch: Dictionary, body: StaticBody3D, p: Vector3) -> void:
	_add(batch, "atc", "box", "tan", p + Vector3(0, 9.0, 0), Vector3(5, 18, 5))
	_add(batch, "atc", "cyl", "steel", p + Vector3(0, 18.3, 0), Vector3(10, 0.6, 10))
	_add(batch, "atc", "cyl", "glass", p + Vector3(0, 20.1, 0), Vector3(8, 3, 8))
	_add(batch, "atc", "cyl", "roof", p + Vector3(0, 21.9, 0), Vector3(9.4, 0.6, 9.4))
	_add(batch, "atc", "cyl", "dark", p + Vector3(0, 24.0, 0), Vector3(0.18, 3.6, 0.18))
	_add(batch, "atc", "ball", "amber", p + Vector3(0, 26.0, 0), Vector3(0.6, 0.6, 0.6))
	_solid(body, p + Vector3(0, 9.0, 0), Vector3(5, 18, 5))
	_solid(body, p + Vector3(0, 20.1, 0), Vector3(8, 4, 8))
	_shadow(body, p, 14.0, 14.0)


static func _radar(batch: Dictionary, body: StaticBody3D, p: Vector3) -> void:
	_add(batch, "radar", "box", "olive", p + Vector3(0, 2.5, 0), Vector3(8, 5, 8))
	_add(batch, "radar", "ball", "white", p + Vector3(0, 8.2, 0), Vector3(9, 9, 9))
	_add(batch, "radar", "cyl", "steel", p + Vector3(10, 3.0, 0), Vector3(0.7, 6, 0.7))
	_add(batch, "radar", "cyl", "white", p + Vector3(10, 7.0, 0), Vector3(6, 0.5, 6), Vector3(1.1, 0, 0))
	_solid(body, p + Vector3(0, 6.0, 0), Vector3(8, 12, 8))
	_shadow(body, p, 16.0, 16.0)


# Pagar keliling dengan celah gerbang di sisi barat.
static func _fence(batch: Dictionary, area: Rect2, y: float) -> void:
	var r: Rect2 = area.grow(-2.0)
	var corners: Array[Vector2] = [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for side in range(4):
		var a: Vector2 = corners[side]
		var b: Vector2 = corners[(side + 1) % 4]
		var count: int = int(a.distance_to(b) / 6.0)
		var span: float = a.distance_to(b) / float(count)
		var yaw: float = -(b - a).angle()
		for i in range(count):
			var p: Vector2 = a.lerp(b, (float(i) + 0.5) / float(count))
			if side == 3 and absf(p.y - Layout.MILITARY_GATE.y) < 16.0:
				continue
			var g: String = "pagar%d_%d" % [side, i * 4 / count]
			var q: Vector2 = a.lerp(b, float(i) / float(count))
			_add(batch, g, "box", "steel", Vector3(q.x, y + 1.3, q.y), Vector3(0.18, 2.6, 0.18))
			for h: float in [1.0, 2.3]:
				_add(batch, g, "box", "steel", Vector3(p.x, y + h, p.y), Vector3(span, 0.08, 0.08), Vector3(0, yaw, 0))


static func _lights(batch: Dictionary, area: Rect2, y: float) -> void:
	for i in range(17):
		var fx: float = 0.215 + 0.0323 * float(i)
		for fz: float in [0.826, 0.958]:
			_add(batch, "lampu_apron", "box", "blue", _at(area, fx, fz, y + 0.2), Vector3(0.35, 0.3, 0.35))
	for i in range(23):
		var fx: float = 0.17 + 0.03 * float(i)
		for fz: float in [0.033, 0.127]:
			_add(batch, "lampu_runway", "box", "amber", _at(area, fx, fz, y + 0.2), Vector3(0.35, 0.3, 0.35))
