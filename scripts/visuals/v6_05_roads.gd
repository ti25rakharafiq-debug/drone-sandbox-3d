extends RefCounted
# V6.05: detail jalan (overlay murah, tanpa collision). Idempotent.

const Layout := preload("res://scripts/world/biome_layout.gd")
const NODE_NAME := "V6_05_ROADS"
const META_HALF := "V6_05_ROAD_HALF"
const HIGHWAY_LIFT := 0.1
const CITY_LIFT := 0.1
const STEP := 4.0
const CHUNK := 24
const TEX := 256
const YELLOW := Color(0.95, 0.72, 0.1)
const WHITE := Color(0.88, 0.88, 0.84)
const CURB := Color(0.66, 0.66, 0.62)
const SAND := Color(0.68, 0.51, 0.31)
const GRAVEL := Color(0.36, 0.34, 0.29)

static var _mats: Dictionary = {}

static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null or DisplayServer.get_name() == "headless" and not Engine.has_meta("v605_test"):
		return
	var sampler := _sampler(terrain, 20261226 if world_seed == 0 else world_seed)
	if not sampler.is_valid():
		return
	var old := world_root.get_node_or_null(NODE_NAME)
	if old != null:
		world_root.remove_child(old)
		old.queue_free()
	var root := Node3D.new()
	root.name = NODE_NAME
	world_root.add_child(root)
	_ensure_mats()
	for road: Dictionary in Layout.get_highways():
		if String(road.get("kind", "")) == "highway":
			_highway(root, road, sampler)
	var half := float(world_root.get_meta(META_HALF, 0.0))
	if half > 0.0:
		_city(root, half, sampler)

static func _sampler(terrain: Variant, world_seed: int) -> Callable:
	if terrain is Callable:
		return terrain
	if terrain is Object and is_instance_valid(terrain) and terrain.has_method("sample_height"):
		var target: Object = terrain
		return func(x: float, z: float) -> float:
			return float(target.call("sample_height", x, z, world_seed))
	return Callable()

# ------------------------------------------------------------- tekstur ---
static func _ensure_mats() -> void:
	if not _mats.is_empty():
		return
	var noise := FastNoiseLite.new()
	noise.seed = 605
	noise.frequency = 0.035
	var rng := RandomNumberGenerator.new()
	rng.seed = 605
	var albedo := Image.create(TEX, TEX, false, Image.FORMAT_RGBA8)
	var bump := Image.create(TEX, TEX, false, Image.FORMAT_RGBA8)
	var rough := Image.create(TEX, TEX, false, Image.FORMAT_RGBA8)
	var detail := Image.create(TEX, TEX, false, Image.FORMAT_RGBA8)
	for y in TEX:
		for x in TEX:
			var grain := rng.randf()
			var patch: float = noise.get_noise_2d(x, y)
			var crack: bool = absf(noise.get_noise_2d(x * 2.3 + 90.0, y * 2.3)) < 0.018 and patch > 0.05
			var tyre: float = maxf(0.0, 1.0 - absf(absf(float(x) / TEX - 0.5) - 0.22) * 14.0)
			var tone: float = 0.23 + (grain - 0.5) * 0.11 + patch * 0.04 - tyre * 0.035
			if crack:
				tone = 0.11
			albedo.set_pixel(x, y, Color(tone, tone, tone * 1.04))
			var h: float = 0.2 if crack else grain
			bump.set_pixel(x, y, Color(h, h, h))
			var r: float = clampf(0.9 - maxf(patch, 0.0) * 0.8 - tyre * 0.12, 0.45, 0.95)
			rough.set_pixel(x, y, Color(r, r, r))
			var a: float = 0.55 if crack else clampf(absf(grain - 0.5) * 0.35 + tyre * 0.14, 0.0, 0.3)
			var d: float = 0.45 if grain > 0.8 and not crack else 0.04
			detail.set_pixel(x, y, Color(d, d, d, a))
	bump.bump_map_to_normal_map(3.0)
	for img: Image in [albedo, bump, rough, detail]:
		img.generate_mipmaps()
	var road := StandardMaterial3D.new()
	road.albedo_texture = ImageTexture.create_from_image(albedo)
	road.normal_enabled = true
	road.normal_texture = ImageTexture.create_from_image(bump)
	road.normal_scale = 0.6
	road.roughness_texture = ImageTexture.create_from_image(rough)
	road.roughness = 1.0
	road.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["road"] = road
	var wear := StandardMaterial3D.new()
	wear.albedo_texture = ImageTexture.create_from_image(detail)
	wear.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wear.cull_mode = BaseMaterial3D.CULL_DISABLED
	wear.render_priority = -1
	_mats["wear"] = wear
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.roughness = 0.6
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["paint"] = paint
	var shoulder := paint.duplicate() as StandardMaterial3D
	shoulder.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shoulder.roughness = 0.95
	shoulder.render_priority = -1
	_mats["shoulder"] = shoulder
	var zebra := Image.create(128, 64, false, Image.FORMAT_RGBA8)
	zebra.fill(Color(0, 0, 0, 0))
	for x in 128:
		for y in 64:
			var bar: bool = y < 44 and (x % 18) < 10
			var stop: bool = y >= 54 and y < 60 and x < 64
			if bar or stop:
				zebra.set_pixel(x, y, WHITE)
	zebra.generate_mipmaps()
	var cross := StandardMaterial3D.new()
	cross.albedo_texture = ImageTexture.create_from_image(zebra)
	cross.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	cross.alpha_scissor_threshold = 0.45
	cross.roughness = 0.65
	cross.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["zebra"] = cross

# --------------------------------------------------------------- mesh ---
static func _tri(st: SurfaceTool, p: Array, uv: Array, col: Array) -> void:
	var order: Array = [0, 1, 2]
	var a: Vector3 = p[0]
	var b: Vector3 = p[1]
	var c: Vector3 = p[2]
	if (a - c).cross(a - b).y < 0.0:
		order = [0, 2, 1]
	for i: int in order:
		st.set_normal(Vector3.UP)
		st.set_uv(uv[i])
		st.set_color(col[i])
		st.add_vertex(p[i])

static func _quad(st: SurfaceTool, p: Array, uv: Array, col: Array) -> void:
	for t: Array in [[0, 1, 2], [0, 2, 3]]:
		_tri(st, [p[t[0]], p[t[1]], p[t[2]]], [uv[t[0]], uv[t[1]], uv[t[2]]], [col[t[0]], col[t[1]], col[t[2]]])

static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

static func _emit(root: Node3D, st: SurfaceTool, kind: String, far: float, tangents: bool = false) -> void:
	if tangents:
		st.generate_tangents()
	var mesh := st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, _mats[kind])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = far
	root.add_child(mi)

# Pita di antara offset samping a0..a1 sepanjang ruas p->q.
static func _strip(st: SurfaceTool, p: Vector3, q: Vector3, np: Vector3, nq: Vector3, a0: float, a1: float, c0: Color, c1: Color, v0: float, v1: float, u0: float = 0.0, u1: float = 1.0) -> void:
	_quad(st, [p + np * a0, p + np * a1, q + nq * a1, q + nq * a0],
		[Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1)], [c0, c1, c1, c0])

static func _highway(root: Node3D, road: Dictionary, sampler: Callable) -> void:
	var src: PackedVector2Array = road["points"]
	var half := float(road["width"]) * 0.5
	var pts: Array[Vector2] = []
	for i in src.size() - 1:
		var n := maxi(1, ceili(src[i].distance_to(src[i + 1]) / STEP))
		for k in n:
			pts.append(src[i].lerp(src[i + 1], float(k) / float(n)))
	pts.append(src[src.size() - 1])
	var line: Array[Vector3] = []
	var sides: Array[Vector3] = []
	for i in pts.size():
		var d: Vector2 = (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		sides.append(Vector3(-d.y, 0.0, d.x))
		var h: float = float(sampler.call(pts[i].x, pts[i].y))
		line.append(Vector3(pts[i].x, h + HIGHWAY_LIFT, pts[i].y))
	var total := pts.size() - 1
	var dist := 0.0
	var first := 0
	while first < total:
		var asphalt := _begin()
		var paint := _begin()
		var edge := _begin()
		for i in range(first, mini(first + CHUNK, total)):
			var p: Vector3 = line[i]
			var q: Vector3 = line[i + 1]
			var np: Vector3 = sides[i]
			var nq: Vector3 = sides[i + 1]
			var next := dist + p.distance_to(q)
			_strip(asphalt, p, q, np, nq, -half, half, Color.WHITE, Color.WHITE, dist / (half * 2.0), next / (half * 2.0))
			var up := Vector3(0.0, 0.012, 0.0)
			for off: float in [-half + 0.45, half - 0.45]:
				_strip(paint, p + up, q + up, np, nq, off - 0.09, off + 0.09, WHITE, WHITE, 0.0, 1.0)
			for off: float in [-0.18, 0.18]:
				_strip(paint, p + up, q + up, np, nq, off - 0.07, off + 0.07, YELLOW, YELLOW, 0.0, 1.0)
			var mid := (p + q) * 0.5
			var sandy: float = clampf(float(Layout.get_weights(mid.x, mid.z).get("desert", 0.0)) * 1.6, 0.0, 1.0)
			var tint: Color = GRAVEL.lerp(SAND, sandy)
			var clear := Color(tint.r, tint.g, tint.b, 0.0)
			var wide := half + lerpf(2.5, 5.5, sandy)
			var down := Vector3(0.0, -0.035, 0.0)
			for s: float in [-1.0, 1.0]:
				_strip(edge, p + down, q + down, np, nq, s * half, s * wide, tint, clear, 0.0, 1.0)
				if sandy > 0.05:
					var lip := Color(SAND.r, SAND.g, SAND.b, sandy * 0.75)
					_strip(edge, p + up, q + up, np, nq, s * (half - 1.4), s * half, clear, lip, 0.0, 1.0)
			dist = next
		_emit(root, asphalt, "road", 420.0, true)
		_emit(root, paint, "paint", 260.0)
		_emit(root, edge, "shoulder", 260.0)
		first += CHUNK

static func _city(root: Node3D, half: float, sampler: Callable) -> void:
	var lines: Array = Layout.get_city_roads()
	lines.sort()
	if lines.size() < 2:
		return
	var curbs: Array[Transform3D] = []
	for axis in 2:
		for c: float in lines:
			for i in lines.size() - 1:
				var a: float = float(lines[i]) + half
				var b: float = float(lines[i + 1]) - half
				if b - a < 9.0:
					continue
				var dir := Vector3(1, 0, 0) if axis == 0 else Vector3(0, 0, 1)
				var side := Vector3(0, 0, 1) if axis == 0 else Vector3(1, 0, 0)
				var mid := dir * (a + b) * 0.5 + side * c
				var y: float = float(sampler.call(mid.x, mid.z))
				if absf(y - 2.0) > 0.35:
					continue
				var p := dir * a + side * c + Vector3(0, y + CITY_LIFT, 0)
				var q := dir * b + side * c + Vector3(0, y + CITY_LIFT, 0)
				var wear := _begin()
				_strip(wear, p, q, side, side, -half, half, Color.WHITE, Color.WHITE, 0.0, (b - a) / (half * 2.0))
				_emit(root, wear, "wear", 150.0)
				var paint := _begin()
				var up := Vector3(0, 0.012, 0)
				var at := a + 6.0
				while at < b - 8.0:
					var s0 := dir * at + side * c + Vector3(0, y + CITY_LIFT, 0)
					_strip(paint, s0 + up, s0 + dir * 2.5 + up, side, side, -0.09, 0.09, YELLOW, YELLOW, 0.0, 1.0)
					at += 5.0
				_emit(root, paint, "paint", 160.0)
				var cross := _begin()
				var w := up * 1.5
				_crossing(cross, p + w, dir, side, half)
				_crossing(cross, q + w, -dir, -side, half)
				_emit(root, cross, "zebra", 160.0)
				for s: float in [-1.0, 1.0]:
					var basis := Basis.from_scale(Vector3(b - a, 1.0, 0.24) if axis == 0 else Vector3(0.24, 1.0, b - a))
					curbs.append(Transform3D(basis, mid + side * s * (half + 0.12) + Vector3(0, y + 0.1, 0)))
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.2, 1.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = CURB
	mat.roughness = 0.85
	box.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = box
	mm.instance_count = curbs.size()
	for i in curbs.size():
		mm.set_instance_transform(i, curbs[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(inst)

# Zebra cross + garis henti di ujung ruas; dir mengarah menjauhi simpang.
static func _crossing(st: SurfaceTool, at: Vector3, dir: Vector3, side: Vector3, half: float) -> void:
	var near := at + dir * 0.6
	var far := at + dir * 4.6
	var white := Color.WHITE
	_quad(st, [near - side * half, near + side * half, far + side * half, far - side * half],
		[Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], [white, white, white, white])
