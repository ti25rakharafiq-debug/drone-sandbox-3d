extends RefCounted
## V6_03: rumput, semak, pohon tropis, dan kelapa berbasis MultiMesh + alpha cutout.
## apply() idempoten: semua node V6_03_* di bawah world_root dihapus sebelum spawn ulang.

const Layout := preload("res://scripts/world/biome_layout.gd")
const RULES_PATH: String = "res://scripts/world/v3/micro_foliage_builder.gd"
const TERRAIN_PATH: String = "res://scripts/world/terrain_chunk_builder.gd"

const TEX_SIZE: int = 256
const KIND_GRASS: int = 0
const KIND_BUSH: int = 1
const KIND_TRUNK: int = 2
const KIND_CANOPY: int = 3
const KIND_PALM_TRUNK: int = 4
const KIND_PALM_CROWN: int = 5
const KIND_AO: int = 6
const NAMES: Array[String] = ["Grass", "Bush", "Trunk", "Canopy", "PalmTrunk", "PalmCrown", "TreeAO"]
const CELLS: Array[float] = [64.0, 64.0, 160.0, 160.0, 160.0, 160.0, 64.0]
const RANGES: Array[float] = [80.0, 115.0, 300.0, 300.0, 300.0, 300.0, 100.0]
# Titik spawn drone yang harus bebas pohon.
const CLEAR_SPOTS: Array[Vector2] = [Vector2(0.0, 62.0), Vector2(-430.0, -390.0), Vector2(-731.0, -663.0), Vector2(-548.0, 365.0)]
const VILLAGE_SPOTS: Array[Vector2] = [
	Vector2(120.0, 640.0), Vector2(-620.0, -80.0), Vector2(460.0, -340.0),
	Vector2(-180.0, -560.0), Vector2(360.0, 680.0)
]

const FOLIAGE_SHADER: String = """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

uniform sampler2D leaf_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float sway = 0.1;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = COLOR.a * sway;
	VERTEX.x += sin(TIME * 1.6 + wp.x * 0.35 + wp.z * 0.21) * w;
	VERTEX.z += sin(TIME * 2.3 + wp.z * 0.41) * w * 0.6;
}

void fragment() {
	vec4 tex = texture(leaf_tex, UV);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ALBEDO = tex.rgb * COLOR.rgb;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ROUGHNESS = 1.0;
	BACKLIGHT = vec3(0.30, 0.24, 0.06);
}
"""

const AO_SHADER: String = """
shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_disabled, shadows_disabled;

void fragment() {
	float d = length(UV - vec2(0.5)) * 2.0;
	ALBEDO = vec3(0.0);
	ALPHA = (1.0 - smoothstep(0.2, 1.0, d)) * 0.45;
}
"""

static var _meshes: Array[Mesh] = []
static var _mats: Array[Material] = []


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null:
		return
	for old: Node in world_root.find_children("V6_03_Foliage*", "", true, false):
		old.get_parent().remove_child(old)
		old.free()
	var ground: Object = null
	if terrain is Object:
		ground = terrain
	if ground == null or not ground.has_method("sample_height"):
		var terrain_script: GDScript = load(TERRAIN_PATH) as GDScript
		ground = terrain_script.new()
	var rules_script: GDScript = load(RULES_PATH) as GDScript
	var rules: Object = rules_script.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash("v6_03_foliage_%d" % world_seed)
	var ctx: Dictionary = {"ground": ground, "rules": rules, "rng": rng, "seed": world_seed, "cells": {}}
	_scatter_grass(ctx)
	_scatter_trees(ctx)
	_ensure_assets()
	var holder: Node3D = Node3D.new()
	holder.name = "V6_03_Foliage"
	var total: int = _commit(holder, ctx["cells"])
	world_root.add_child(holder)
	print("[V6_03] foliage instances=%d batches=%d" % [total, holder.get_child_count()])


# ---------- penempatan ----------

static func _h(ctx: Dictionary, x: float, z: float) -> float:
	var ground: Object = ctx["ground"]
	return float(ground.call("sample_height", x, z, ctx["seed"]))


static func _ground_ok(ctx: Dictionary, p: Vector2) -> bool:
	if absf(p.x) < 345.0 and absf(p.y) < 345.0:
		return false
	if Layout.MILITARY_RECT.grow(12.0).has_point(p):
		return false
	var rules: Object = ctx["rules"]
	if not bool(rules.call("_allowed", p)):
		return false
	var y: float = _h(ctx, p.x, p.y)
	if y < 0.3:
		return false
	return absf(_h(ctx, p.x + 2.0, p.y) - y) < 1.6 and absf(_h(ctx, p.x, p.y + 2.0) - y) < 1.6


static func _tree_ok(ctx: Dictionary, p: Vector2) -> bool:
	if not _ground_ok(ctx, p):
		return false
	if float(Layout.get_city_density(p.x, p.y)) > 0.5:
		return false
	if p.distance_to(Layout.CANDI_CENTER) < 45.0:
		return false
	for v: Vector2 in VILLAGE_SPOTS:
		if p.distance_to(v) < 95.0:
			return false
	for c: Vector2 in CLEAR_SPOTS:
		if p.distance_to(c) < 16.0:
			return false
	for o: Vector2 in [Vector2(6.0, 0.0), Vector2(-6.0, 0.0), Vector2(0.0, 6.0), Vector2(0.0, -6.0)]:
		if Layout.get_road_factor(p.x + o.x, p.y + o.y) > 0.08:
			return false
	return true


static func _push(ctx: Dictionary, kind: int, xf: Transform3D, tint: Color) -> void:
	var cells: Dictionary = ctx["cells"]
	var size: float = CELLS[kind]
	var key: Vector3i = Vector3i(floori(xf.origin.x / size), floori(xf.origin.z / size), kind)
	if not cells.has(key):
		cells[key] = []
	var list: Array = cells[key]
	list.append([xf, tint])


static func _tint(rng: RandomNumberGenerator) -> Color:
	var tones: Array[Color] = [Color(1.0, 1.0, 1.0), Color(1.15, 1.08, 0.72), Color(0.78, 0.92, 0.88), Color(0.92, 1.12, 0.85)]
	var c: Color = tones[rng.randi_range(0, tones.size() - 1)]
	var k: float = rng.randf_range(0.9, 1.08)
	return Color(c.r * k, c.g * k, c.b * k, 1.0)


static func _basis(rng: RandomNumberGenerator, s_min: float, s_max: float) -> Basis:
	var s: float = rng.randf_range(s_min, s_max)
	return Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s, s, s))


static func _clump(ctx: Dictionary, hub: Vector2) -> int:
	var rng: RandomNumberGenerator = ctx["rng"]
	var placed: int = 0
	var tint: Color = _tint(rng)
	for i in range(8):
		var p: Vector2 = hub + Vector2(rng.randf_range(-3.5, 3.5), rng.randf_range(-3.5, 3.5))
		if not _ground_ok(ctx, p):
			continue
		var at: Vector3 = Vector3(p.x, _h(ctx, p.x, p.y) - 0.03, p.y)
		if i == 7 and rng.randf() < 0.7:
			_push(ctx, KIND_BUSH, Transform3D(_basis(rng, 0.7, 1.35), at), tint)
		else:
			_push(ctx, KIND_GRASS, Transform3D(_basis(rng, 0.75, 1.4), at), tint)
		placed += 1
	return placed


static func _ring_grass(ctx: Dictionary, center: Vector2, r_min: float, r_max: float, count: int) -> void:
	var rng: RandomNumberGenerator = ctx["rng"]
	var placed: int = 0
	var tries: int = 0
	while placed < count and tries < count:
		tries += 1
		var a: float = rng.randf() * TAU
		var r: float = sqrt(rng.randf_range(r_min * r_min, r_max * r_max))
		placed += _clump(ctx, center + Vector2(cos(a), sin(a)) * r)


static func _roadside(rng: RandomNumberGenerator, roads: Array, off_min: float, off_max: float) -> Vector2:
	var road: Dictionary = roads[rng.randi_range(0, roads.size() - 1)]
	var points: PackedVector2Array = road["points"]
	var i: int = rng.randi_range(0, points.size() - 2)
	var a: Vector2 = points[i]
	var b: Vector2 = points[i + 1]
	var side: float = 1.0 if rng.randf() < 0.5 else -1.0
	var out: Vector2 = (b - a).orthogonal().normalized() * side
	return a.lerp(b, rng.randf()) + out * (float(road["width"]) * 0.5 + rng.randf_range(off_min, off_max))


static func _scatter_grass(ctx: Dictionary) -> void:
	var rng: RandomNumberGenerator = ctx["rng"]
	var roads: Array = Layout.get_highways()
	for i in range(650):
		_clump(ctx, _roadside(rng, roads, 13.0, 30.0))
	_ring_grass(ctx, Vector2.ZERO, 350.0, 720.0, 4200)
	_ring_grass(ctx, Layout.FOREST_TRAILHEAD, 0.0, 180.0, 1400)
	_ring_grass(ctx, Vector2(-430.0, -390.0), 0.0, 130.0, 1000)
	_ring_grass(ctx, Layout.CANDI_CENTER, 45.0, 170.0, 800)
	_ring_grass(ctx, Layout.LAKE_CENTER, Layout.LAKE_RADIUS + 28.0, Layout.LAKE_RADIUS + 90.0, 1600)
	for i in range(900):
		_clump(ctx, Vector2(rng.randf_range(-1500.0, 1500.0), rng.randf_range(-1400.0, 1160.0)))


static func _add_tree(ctx: Dictionary, p: Vector2) -> bool:
	if not _tree_ok(ctx, p):
		return false
	var rng: RandomNumberGenerator = ctx["rng"]
	var y: float = _h(ctx, p.x, p.y)
	var basis: Basis = _basis(rng, 0.8, 1.35)
	var xf: Transform3D = Transform3D(basis, Vector3(p.x, y - 0.1, p.y))
	_push(ctx, KIND_TRUNK, xf, Color.WHITE)
	_push(ctx, KIND_CANOPY, xf, _tint(rng))
	_add_ao(ctx, p, y, 4.2 * basis.get_scale().x)
	return true


static func _add_palm(ctx: Dictionary, p: Vector2) -> bool:
	if not _tree_ok(ctx, p):
		return false
	var rng: RandomNumberGenerator = ctx["rng"]
	var y: float = _h(ctx, p.x, p.y)
	var basis: Basis = _basis(rng, 0.85, 1.25)
	var xf: Transform3D = Transform3D(basis, Vector3(p.x, y - 0.1, p.y))
	_push(ctx, KIND_PALM_TRUNK, xf, Color.WHITE)
	_push(ctx, KIND_PALM_CROWN, xf, _tint(rng))
	_add_ao(ctx, p, y, 2.6 * basis.get_scale().x)
	return true


static func _add_ao(ctx: Dictionary, p: Vector2, y: float, radius: float) -> void:
	var slope: Vector3 = Vector3(_h(ctx, p.x - 2.0, p.y) - _h(ctx, p.x + 2.0, p.y), 4.0, _h(ctx, p.x, p.y - 2.0) - _h(ctx, p.x, p.y + 2.0)).normalized()
	var basis: Basis = Basis(Quaternion(Vector3.UP, slope)) * Basis.from_scale(Vector3(radius, 1.0, radius))
	_push(ctx, KIND_AO, Transform3D(basis, Vector3(p.x, y + 0.15, p.y)), Color.WHITE)


static func _scatter_trees(ctx: Dictionary) -> void:
	var rng: RandomNumberGenerator = ctx["rng"]
	var roads: Array = Layout.get_highways()
	var placed: int = 0
	var tries: int = 0
	while placed < 340 and tries < 1400:
		tries += 1
		if _add_tree(ctx, Vector2(rng.randf_range(-1100.0, -300.0), rng.randf_range(-1100.0, -300.0))):
			placed += 1
	placed = 0
	tries = 0
	while placed < 320 and tries < 400:
		tries += 1
		var hub: Vector2 = Vector2(rng.randf_range(-1500.0, 1500.0), rng.randf_range(-1400.0, 1120.0))
		for i in range(4):
			if _add_tree(ctx, hub + Vector2(rng.randf_range(-11.0, 11.0), rng.randf_range(-11.0, 11.0))):
				placed += 1
	for i in range(260):
		_add_tree(ctx, _roadside(rng, roads, 16.0, 28.0))
	placed = 0
	tries = 0
	while placed < 90 and tries < 500:
		tries += 1
		var a: float = rng.randf() * TAU
		var r: float = rng.randf_range(Layout.LAKE_RADIUS + 32.0, Layout.LAKE_RADIUS + 70.0)
		if _add_palm(ctx, Layout.LAKE_CENTER + Vector2(cos(a), sin(a)) * r):
			placed += 1
	for i in range(160):
		_add_palm(ctx, Vector2(rng.randf_range(-1300.0, 900.0), rng.randf_range(1140.0, 1200.0)))


static func _commit(holder: Node3D, cells: Dictionary) -> int:
	var total: int = 0
	for key: Vector3i in cells:
		var list: Array = cells[key]
		var kind: int = key.z
		var sum_y: float = 0.0
		for item: Array in list:
			var item_xf: Transform3D = item[0]
			sum_y += item_xf.origin.y
		var size: float = CELLS[kind]
		var origin: Vector3 = Vector3((key.x + 0.5) * size, sum_y / list.size(), (key.y + 0.5) * size)
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _meshes[kind]
		mm.instance_count = list.size()
		for i in range(list.size()):
			var entry: Array = list[i]
			var xf: Transform3D = entry[0]
			var tint: Color = entry[1]
			xf.origin -= origin
			mm.set_instance_transform(i, xf)
			mm.set_instance_color(i, tint)
		var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
		inst.name = "V6_03_%s_%d_%d" % [NAMES[kind], key.x, key.y]
		inst.position = origin
		inst.multimesh = mm
		inst.material_override = _mats[kind]
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = RANGES[kind]
		inst.visibility_range_end_margin = 6.0
		holder.add_child(inst)
		total += list.size()
	return total


# ---------- tekstur prosedural (dibuat sekali) ----------

static func _blank(base: Color) -> Image:
	var img: Image = Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(base.r, base.g, base.b, 0.0))
	return img


static func _finish(img: Image) -> ImageTexture:
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# Daun lonjong dari a ke b dengan tulang daun lebih terang.
static func _paint_leaf(img: Image, a: Vector2, b: Vector2, half: float, color: Color) -> void:
	var ab: Vector2 = b - a
	var len_sq: float = maxf(ab.length_squared(), 1.0)
	var x0: int = maxi(0, int(minf(a.x, b.x) - half))
	var x1: int = mini(TEX_SIZE - 1, int(maxf(a.x, b.x) + half))
	var y0: int = maxi(0, int(minf(a.y, b.y) - half))
	var y1: int = mini(TEX_SIZE - 1, int(maxf(a.y, b.y) + half))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var p: Vector2 = Vector2(x, y)
			var t: float = clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
			var d: float = p.distance_to(a + ab * t)
			if d <= half * sin(PI * (t * 0.92 + 0.04)):
				var shade: float = 1.18 if d < 0.9 else 0.85 + 0.3 * t
				img.set_pixel(x, y, Color(color.r * shade, color.g * shade, color.b * shade, 1.0))


static func _leaf_texture() -> ImageTexture:
	var img: Image = _blank(Color(0.20, 0.42, 0.12))
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 6031
	var greens: Array[Color] = [Color(0.13, 0.32, 0.09), Color(0.20, 0.44, 0.11), Color(0.30, 0.55, 0.14), Color(0.42, 0.62, 0.16)]
	for i in range(190):
		var a: float = rng.randf() * TAU
		var hub: Vector2 = Vector2(128.0, 128.0) + Vector2(cos(a), sin(a)) * sqrt(rng.randf()) * 96.0
		var out: float = a + rng.randf_range(-1.0, 1.0)
		var tip: Vector2 = hub + Vector2(cos(out), sin(out)) * rng.randf_range(18.0, 30.0)
		_paint_leaf(img, hub, tip, rng.randf_range(6.0, 10.0), greens[mini(3, int(float(i) / 48.0))])
	return _finish(img)


static func _grass_texture() -> ImageTexture:
	var img: Image = _blank(Color(0.28, 0.48, 0.13))
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 6032
	for i in range(46):
		var foot: Vector2 = Vector2(rng.randf_range(40.0, 216.0), 262.0)
		var tip: Vector2 = Vector2(clampf(foot.x + rng.randf_range(-70.0, 70.0), 8.0, 248.0), rng.randf_range(12.0, 150.0))
		var g: float = rng.randf()
		_paint_leaf(img, foot, tip, rng.randf_range(4.5, 8.0), Color(0.20 + 0.24 * g, 0.40 + 0.24 * g, 0.09 + 0.07 * g))
	return _finish(img)


static func _frond_texture() -> ImageTexture:
	var img: Image = _blank(Color(0.22, 0.46, 0.12))
	for i in range(20):
		var x: float = 8.0 + i * 11.5
		var reach: float = 108.0 * sin(PI * (float(i) + 1.0) / 22.0)
		_paint_leaf(img, Vector2(x, 128.0), Vector2(x + 34.0, 128.0 - reach), 7.0, Color(0.24, 0.50, 0.12))
		_paint_leaf(img, Vector2(x, 128.0), Vector2(x + 34.0, 128.0 + reach), 7.0, Color(0.18, 0.40, 0.10))
	_paint_leaf(img, Vector2(0.0, 128.0), Vector2(255.0, 128.0), 4.0, Color(0.42, 0.48, 0.16))
	return _finish(img)


static func _bark_texture() -> ImageTexture:
	var img: Image = _blank(Color.BLACK)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 6033
	for y in range(TEX_SIZE):
		for x in range(TEX_SIZE):
			var u: float = float(x) / float(TEX_SIZE)
			var v: float = float(y) / float(TEX_SIZE)
			var ridge: float = absf(sin(TAU * 9.0 * u + 1.8 * sin(TAU * 3.0 * v) + sin(TAU * (7.0 * v + 2.0 * u))))
			var k: float = 0.55 + 0.55 * ridge + rng.randf_range(-0.12, 0.12)
			img.set_pixel(x, y, Color(0.36 * k, 0.26 * k, 0.17 * k, 1.0))
	return _finish(img)


# ---------- mesh ----------

static func _vert(st: SurfaceTool, v: Vector3, uv: Vector2, normal: Vector3, color: Color) -> void:
	st.set_color(color)
	st.set_uv(uv)
	st.set_normal(normal)
	st.add_vertex(v)


# Kartu daun. low/high = warna tepi bawah/atas; alpha = bobot goyang angin.
static func _card(st: SurfaceTool, center: Vector3, right: Vector3, up: Vector3, normal: Vector3, low: Color, high: Color) -> void:
	var a: Vector3 = center - right - up
	var b: Vector3 = center + right - up
	var c: Vector3 = center + right + up
	var d: Vector3 = center - right + up
	_vert(st, a, Vector2(0.0, 1.0), normal, low)
	_vert(st, b, Vector2(1.0, 1.0), normal, low)
	_vert(st, c, Vector2(1.0, 0.0), normal, high)
	_vert(st, a, Vector2(0.0, 1.0), normal, low)
	_vert(st, c, Vector2(1.0, 0.0), normal, high)
	_vert(st, d, Vector2(0.0, 0.0), normal, high)


static func _cross(st: SurfaceTool, base: Vector3, half_w: float, height: float, low: Color, high: Color) -> void:
	for i in range(3):
		var a: float = PI * i / 3.0
		var right: Vector3 = Vector3(cos(a), 0.0, sin(a)) * half_w
		_card(st, base + Vector3(0.0, height * 0.5, 0.0), right, Vector3(0.0, height * 0.5, 0.0), Vector3.UP, low, high)


static func _begin() -> SurfaceTool:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _grass_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	_cross(st, Vector3.ZERO, 0.55, 0.75, Color(0.62, 0.62, 0.62, 0.0), Color(1.0, 1.0, 1.0, 1.0))
	return st.commit()


static func _bush_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	_cross(st, Vector3(0.0, -0.1, 0.0), 0.9, 1.35, Color(0.45, 0.45, 0.45, 0.0), Color(1.0, 1.0, 1.0, 0.7))
	_card(st, Vector3(0.0, 0.8, 0.0), Vector3(0.75, 0.0, 0.0), Vector3(0.0, 0.12, 0.75), Vector3.UP, Color(0.85, 0.85, 0.85, 0.5), Color(1.0, 1.0, 1.0, 0.7))
	return st.commit()


# Batang meruncing; warna pangkal dan pucuk digelapkan sebagai AO palsu.
static func _trunk_mesh(height: float, r_base: float, r_top: float, lean: float) -> ArrayMesh:
	var st: SurfaceTool = _begin()
	var rings: int = 4
	for j in range(rings):
		var t0: float = float(j) / float(rings)
		var t1: float = float(j + 1) / float(rings)
		var c0: Vector3 = Vector3(lean * t0 * t0, height * t0, 0.0)
		var c1: Vector3 = Vector3(lean * t1 * t1, height * t1, 0.0)
		var r0: float = lerpf(r_base, r_top, t0)
		var r1: float = lerpf(r_base, r_top, t1)
		var col0: Color = Color(0.55, 0.55, 0.55) if j == 0 else Color.WHITE
		var col1: Color = Color(0.6, 0.6, 0.6) if j == rings - 1 else Color.WHITE
		for i in range(7):
			var u0: float = float(i) / 7.0
			var u1: float = float(i + 1) / 7.0
			var n0: Vector3 = Vector3(cos(TAU * u0), 0.0, sin(TAU * u0))
			var n1: Vector3 = Vector3(cos(TAU * u1), 0.0, sin(TAU * u1))
			_vert(st, c0 + n0 * r0, Vector2(u0, t0 * 3.0), n0, col0)
			_vert(st, c0 + n1 * r0, Vector2(u1, t0 * 3.0), n1, col0)
			_vert(st, c1 + n1 * r1, Vector2(u1, t1 * 3.0), n1, col1)
			_vert(st, c0 + n0 * r0, Vector2(u0, t0 * 3.0), n0, col0)
			_vert(st, c1 + n1 * r1, Vector2(u1, t1 * 3.0), n1, col1)
			_vert(st, c1 + n0 * r1, Vector2(u0, t1 * 3.0), n0, col1)
	return st.commit()


static func _canopy_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	var blobs: Array[Vector4] = [
		Vector4(0.0, 4.6, 0.0, 2.1), Vector4(1.7, 4.1, 0.4, 1.5), Vector4(-1.6, 4.3, -0.5, 1.6),
		Vector4(0.3, 4.0, -1.7, 1.4), Vector4(-0.4, 4.2, 1.7, 1.5), Vector4(0.2, 6.1, 0.1, 1.6)
	]
	for blob: Vector4 in blobs:
		var c: Vector3 = Vector3(blob.x, blob.y, blob.z)
		var r: float = blob.w
		var lit: float = clampf((c.y - 3.6) / 2.4, 0.0, 1.0)
		var low: Color = Color(0.42 + 0.25 * lit, 0.42 + 0.25 * lit, 0.42 + 0.25 * lit, 0.4)
		var high: Color = Color(0.82 + 0.28 * lit, 0.82 + 0.28 * lit, 0.82 + 0.28 * lit, 1.0)
		var out: Vector3 = (Vector3(c.x, 1.5, c.z)).normalized()
		for i in range(3):
			var a: float = PI * i / 3.0 + blob.x
			_card(st, c, Vector3(cos(a), 0.0, sin(a)) * r, Vector3(0.0, r * 0.85, 0.0), out, low, high)
		_card(st, c, Vector3(r, 0.0, 0.0), Vector3(0.0, r * 0.2, r * 0.95), Vector3.UP, high, high)
	return st.commit()


static func _palm_crown_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	var top: Vector3 = Vector3(1.1, 7.0, 0.0)
	for i in range(8):
		var a: float = TAU * i / 8.0
		var out: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var side: Vector3 = Vector3(-out.z, 0.0, out.x) * 0.75
		var mid: Vector3 = top + out * 1.7 + Vector3(0.0, 0.55 + 0.25 * float(i % 2), 0.0)
		var tip: Vector3 = top + out * 3.4 + Vector3(0.0, -0.8, 0.0)
		var pts: Array[Vector3] = [top, mid, tip]
		for s in range(2):
			var p0: Vector3 = pts[s]
			var p1: Vector3 = pts[s + 1]
			var u0: float = 0.5 * s
			var u1: float = 0.5 * (s + 1)
			var c0: Color = Color(0.75, 0.75, 0.75, 0.5 * s)
			var c1: Color = Color(1.0, 1.0, 1.0, 0.5 * (s + 1))
			_vert(st, p0 - side, Vector2(u0, 0.0), Vector3.UP, c0)
			_vert(st, p1 - side, Vector2(u1, 0.0), Vector3.UP, c1)
			_vert(st, p1 + side, Vector2(u1, 1.0), Vector3.UP, c1)
			_vert(st, p0 - side, Vector2(u0, 0.0), Vector3.UP, c0)
			_vert(st, p1 + side, Vector2(u1, 1.0), Vector3.UP, c1)
			_vert(st, p0 + side, Vector2(u0, 1.0), Vector3.UP, c0)
	return st.commit()


static func _ao_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	_card(st, Vector3.ZERO, Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3.UP, Color.WHITE, Color.WHITE)
	return st.commit()


static func _foliage_material(shader: Shader, tex: Texture2D, sway: float) -> ShaderMaterial:
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("leaf_tex", tex)
	mat.set_shader_parameter("sway", sway)
	return mat


static func _ensure_assets() -> void:
	if not _meshes.is_empty():
		return
	var shader: Shader = Shader.new()
	shader.code = FOLIAGE_SHADER
	var ao_shader: Shader = Shader.new()
	ao_shader.code = AO_SHADER
	var ao_mat: ShaderMaterial = ShaderMaterial.new()
	ao_mat.shader = ao_shader
	var bark: StandardMaterial3D = StandardMaterial3D.new()
	bark.albedo_texture = _bark_texture()
	bark.vertex_color_use_as_albedo = true
	bark.roughness = 1.0
	var leaves: ImageTexture = _leaf_texture()
	_meshes = [
		_grass_mesh(), _bush_mesh(), _trunk_mesh(4.6, 0.42, 0.2, 0.0), _canopy_mesh(),
		_trunk_mesh(7.0, 0.3, 0.17, 1.1), _palm_crown_mesh(), _ao_mesh()
	]
	_mats = [
		_foliage_material(shader, _grass_texture(), 0.12), _foliage_material(shader, leaves, 0.08),
		bark, _foliage_material(shader, leaves, 0.18),
		bark, _foliage_material(shader, _frond_texture(), 0.3), ao_mat
	]
