class_name DesertZoneBuilder
extends RefCounted
# Gurun: piramida, oasis, saguaro, tumbleweed, debu, sabana, batu, mesa, camp, dan jalan tanah.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TERRAIN_PATH: String = "res://scripts/world/terrain_chunk_builder.gd"
const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
const V609 := preload("res://scripts/visuals/v6_09_landmarks.gd")
# v6_09-patched
const CACTUS_COUNT: int = 110
const ROCK_COUNT: int = 110
const GRASS_COUNT: int = 900
const SCRUB_COUNT: int = 260
const ACACIA_COUNT: int = 90
const TUMBLEWEED_COUNT: int = 12
const CELL_SIZE: float = 90.0
const CACTUS_RANGE: float = 95.0
const CACTUS_MARGIN: float = 5.0
const ROCK_RANGE: float = 90.0
const ROCK_MARGIN: float = 5.0
const GRASS_RANGE: float = 85.0
const LANDMARK_RANGE: float = 240.0
const PYRAMID_RANGE: float = 250.0
const PYRAMID_RESERVE: float = 115.0
const OASIS_RADIUS: float = 14.0
const OASIS_RESERVE: float = 30.0

var _mats: Dictionary = {}
var _layout: Script = null
var _layout_funcs: Array = []
var _vmat: StandardMaterial3D = null
var _rect: Rect2 = TerrainB.DESERT_RECT
var _camp: Vector2 = TerrainB.DESERT_CAMP
var _pyramid: Vector2 = Vector2.ZERO
var _oasis: Vector2 = Vector2.ZERO
var _half: float = 1024.0
var _guard: V3Guard = null


class V3Guard extends RefCounted:
	# Penjaga clearance v3.0: pakai helper V3FeatureFlags bila ada, jika tidak pakai konstanta kontrak.
	const FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
	const RICE: Array = [
		[Vector2(-360.0, -640.0), Vector2i(4, 4), 0.12], [Vector2(180.0, -680.0), Vector2i(3, 4), -0.08],
		[Vector2(430.0, -660.0), Vector2i(2, 4), 0.25], [Vector2(560.0, -120.0), Vector2i(4, 4), 0.05],
		[Vector2(680.0, 60.0), Vector2i(2, 2), -0.15], [Vector2(-240.0, 820.0), Vector2i(4, 4), 0.08],
		[Vector2(220.0, 920.0), Vector2i(3, 4), -0.10], [Vector2(-40.0, 1020.0), Vector2i(2, 4), 0.04],
		[Vector2(-720.0, -160.0), Vector2i(3, 4), 0.18], [Vector2(-600.0, 100.0), Vector2i(2, 2), -0.12]
	]
	const WORSHIP: Array[Vector2] = [
		Vector2(-200.0, -200.0), Vector2(120.0, 640.0), Vector2(200.0, -200.0), Vector2(-620.0, -80.0), Vector2(-200.0, 200.0),
		Vector2(460.0, -340.0), Vector2(200.0, 200.0), Vector2(-180.0, -560.0), Vector2(40.0, -280.0), Vector2(360.0, 680.0)
	]
	const STREAM: Array[Vector2] = [
		Vector2(-1065.0, -975.0), Vector2(-1140.0, -760.0), Vector2(-1170.0, -480.0), Vector2(-1120.0, -180.0),
		Vector2(-1030.0, 80.0), Vector2(-940.0, 290.0), Vector2(-880.0, 400.0)
	]

	var _flags: Script = null
	var _methods: Dictionary = {}
	var _consts: Dictionary = {}

	func _init() -> void:
		if not ResourceLoader.exists(FLAGS_PATH):
			return
		var res: Resource = load(FLAGS_PATH)
		if res is GDScript and (res as GDScript).can_instantiate():
			_flags = res as Script
			_consts = _flags.get_script_constant_map()
			for method: Dictionary in _flags.get_script_method_list():
				_methods[method["name"]] = true

	func flag(key: String, fallback: bool) -> bool:
		var value: Variant = _consts.get(key, fallback)
		return bool(value)

	func in_rice(x: float, z: float, pad: float) -> bool:
		if not flag("ENABLE_RICE_FIELDS", true):
			return false
		if _methods.has("is_in_rice_field"):
			return bool(_flags.call("is_in_rice_field", x, z, pad))
		for item: Array in RICE:
			var center: Vector2 = item[0]
			var grid: Vector2i = item[1]
			var yaw: float = item[2]
			var local: Vector2 = (Vector2(x, z) - center).rotated(yaw)
			if absf(local.x) <= grid.x * 6.0 + pad and absf(local.y) <= grid.y * 6.0 + pad:
				return true
		return false

	func near_worship(x: float, z: float, radius: float) -> bool:
		if not flag("ENABLE_WORSHIP_BUILDINGS", true):
			return false
		if _methods.has("is_near_worship"):
			return bool(_flags.call("is_near_worship", x, z, radius))
		var p: Vector2 = Vector2(x, z)
		for site: Vector2 in WORSHIP:
			if p.distance_to(site) < radius:
				return true
		return false


# Tumbleweed bergelinding dan debu yang mengikuti kamera drone.
class DesertAir extends Node3D:
	var area: Rect2 = Rect2()
	var terrain: RefCounted = null
	var world_seed: int = 0
	var wind: Vector2 = Vector2(1.0, 0.35).normalized()
	var weeds: Array[MeshInstance3D] = []
	var speeds: PackedFloat32Array = PackedFloat32Array()
	var radii: PackedFloat32Array = PackedFloat32Array()
	var dust: CPUParticles3D = null
	var clock: float = 0.0
	var idle: float = 0.0

	func ground(x: float, z: float) -> float:
		return float(terrain.call("sample_height", x, z, world_seed))

	func _process(delta: float) -> void:
		idle -= delta
		if idle > 0.0:
			return
		var cam: Camera3D = get_viewport().get_camera_3d()
		if cam == null:
			return
		var eye: Vector3 = cam.global_position
		var flat: Vector2 = Vector2(eye.x, eye.z)
		var near: bool = area.grow(140.0).has_point(flat)
		if not near:
			idle = 0.5
		for weed: MeshInstance3D in weeds:
			if weed.visible != near:
				weed.visible = near
		var inside: bool = area.grow(30.0).has_point(flat)
		if inside:
			var floor_y: float = ground(eye.x, eye.z)
			inside = eye.y - floor_y < 40.0
			dust.global_position = Vector3(eye.x + wind.x * -8.0, floor_y + 2.5, eye.z + wind.y * -8.0)
		if dust.emitting != inside:
			dust.emitting = inside
		if not near:
			return
		clock += delta
		var roll_axis: Vector3 = Vector3(wind.y, 0.0, -wind.x).normalized()
		for i in range(weeds.size()):
			var weed: MeshInstance3D = weeds[i]
			var gust: float = 1.0 + 0.35 * sin(clock * 0.9 + i * 1.7)
			var step: float = speeds[i] * gust * delta
			var x: float = weed.position.x + wind.x * step
			var z: float = weed.position.z + wind.y * step
			if x > area.end.x:
				x = area.position.x
			elif x < area.position.x:
				x = area.end.x
			if z > area.end.y:
				z = area.position.y
			elif z < area.position.y:
				z = area.end.y
			var hop: float = absf(sin(clock * 2.6 + i * 2.1)) * 0.6
			weed.position = Vector3(x, ground(x, z) + radii[i] + hop, z)
			weed.rotate(roll_axis, step / radii[i])


func build(world_seed: int, terrain: TerrainB) -> Node3D:
	_read_layout()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 303
	var root: Node3D = Node3D.new()
	root.name = "Desert"
	var solids: StaticBody3D = StaticBody3D.new()
	solids.name = "DesertColliders"
	solids.collision_layer = 1
	solids.collision_mask = 0
	root.add_child(solids)
	_build_pyramids(root, solids, world_seed, terrain)
	_build_oasis(root, solids, rng, world_seed, terrain)
	_build_cacti(root, solids, rng, world_seed, terrain)
	_build_rocks(root, solids, rng, world_seed, terrain)
	_build_savanna(root, solids, rng, world_seed, terrain)
	_build_landmarks(root, solids, world_seed, terrain)
	_build_camp(root, solids, world_seed, terrain)
	_build_road(root, world_seed, terrain)
	_build_air(root, rng, world_seed, terrain)
	_mats.clear()
	_layout_funcs.clear()
	_guard = null
	return root


func _read_layout() -> void:
	var terrain_script: Script = load(TERRAIN_PATH) as Script
	_half = float(terrain_script.get_script_constant_map().get("WORLD_HALF", 1024.0))
	if ResourceLoader.exists(LAYOUT_PATH):
		_layout = load(LAYOUT_PATH) as Script
	var consts: Dictionary = {}
	_layout_funcs.clear()
	if _layout != null:
		consts = _layout.get_script_constant_map()
		for method: Dictionary in _layout.get_script_method_list():
			_layout_funcs.append(method["name"])
	_rect = consts.get("DESERT_RECT", _rect)
	_camp = consts.get("DESERT_CAMP", _camp)
	_pyramid = consts.get("PYRAMID_CENTER", _rect.position + _rect.size * Vector2(0.75, 0.23))
	_oasis = consts.get("OASIS_CENTER", _rect.position + _rect.size * Vector2(0.22, 0.25))


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_mats[key] = m
	return _mats[key]


func _vertex_mat() -> StandardMaterial3D:
	if _vmat == null:
		_vmat = StandardMaterial3D.new()
		_vmat.vertex_color_use_as_albedo = true
		_vmat.vertex_color_is_srgb = true
		_vmat.roughness = 0.95
		_vmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _vmat


func _road_factor(x: float, z: float) -> float:
	if _layout_funcs.has("get_road_info"):
		var info: Dictionary = _layout.call("get_road_info", x, z)
		return float(info.get("factor", 0.0))
	if _layout_funcs.has("get_road_factor"):
		return float(_layout.call("get_road_factor", x, z))
	return 0.0


# pad = radius objek; titik tengah dan empat sisinya harus bebas jalan.
func _road_clear(p: Vector2, pad: float = 0.0) -> bool:
	if _road_factor(p.x, p.y) >= 0.2:
		return false
	if pad > 0.0:
		for o: Vector2 in [Vector2(pad, 0.0), Vector2(-pad, 0.0), Vector2(0.0, pad), Vector2(0.0, -pad)]:
			if _road_factor(p.x + o.x, p.y + o.y) >= 0.2:
				return false
	return true


# v3.0: kota diperluas, laut selatan, sawah, dan rumah ibadah.
func _v3_blocked(p: Vector2, pad: float) -> bool:
	if absf(p.x) < 340.0 + pad and absf(p.y) < 340.0 + pad:
		return true
	if p.y > 1200.0 - pad:
		return true
	if _guard == null:
		_guard = V3Guard.new()
	return _guard.in_rice(p.x, p.y, pad + 4.0) or _guard.near_worship(p.x, p.y, 24.0 + pad)


func _is_free(p: Vector2, pad: float = 0.0) -> bool:
	if _v3_blocked(p, pad):
		return false
	if p.distance_to(_camp) < 70.0 + pad:
		return false
	if p.distance_to(_pyramid) < PYRAMID_RESERVE + pad or p.distance_to(_oasis) < OASIS_RESERVE + pad:
		return false
	return _road_clear(p, pad)


# Vector2.INF bila tidak menemukan titik bebas.
func _random_spot(rng: RandomNumberGenerator, pad: float) -> Vector2:
	var r: Rect2 = _rect.grow(-12.0)
	for attempt in range(30):
		var p: Vector2 = Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		if absf(p.x) < _half and absf(p.y) < _half and _is_free(p, pad):
			return p
	return Vector2.INF


# Titik di pita transisi di luar gurun; makin jauh makin jarang. Vector2.INF bila gagal.
func _band_spot(rng: RandomNumberGenerator, width: float) -> Vector2:
	var r: Rect2 = _rect.grow(width)
	for attempt in range(30):
		var p: Vector2 = Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		var dx: float = maxf(maxf(_rect.position.x - p.x, p.x - _rect.end.x), 0.0)
		var dz: float = maxf(maxf(_rect.position.y - p.y, p.y - _rect.end.y), 0.0)
		var d: float = Vector2(dx, dz).length()
		var inside: float = minf(minf(p.x - _rect.position.x, _rect.end.x - p.x), minf(p.y - _rect.position.y, _rect.end.y - p.y))
		if inside > 45.0 or rng.randf() < d / width:
			continue
		if absf(p.x) > _half - 8.0 or absf(p.y) > _half - 8.0:
			continue
		if maxf(absf(p.x), absf(p.y)) < 300.0 or not _is_free(p, 4.0):
			continue
		if _layout != null:
			var consts: Dictionary = _layout.get_script_constant_map()
			var mil: Rect2 = consts.get("MILITARY_RECT", Rect2(300.0, 160.0, 360.0, 360.0))
			if mil.grow(30.0).has_point(p):
				continue
		return p
	return Vector2.INF


func _cell_of(pos: Vector3) -> Vector2i:
	var origin: Vector2 = _rect.position
	return Vector2i(floori((pos.x - origin.x) / CELL_SIZE), floori((pos.z - origin.y) / CELL_SIZE))


func _set_range(node: GeometryInstance3D, distance: float, margin: float) -> void:
	node.visibility_range_end = distance
	node.visibility_range_end_margin = margin
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _group_add(group: Dictionary, xform: Transform3D) -> void:
	var cell: Vector2i = _cell_of(xform.origin)
	if not group.has(cell):
		group[cell] = []
	group[cell].append(xform)


# Satu MultiMesh per petak. Node diletakkan di pusat petak agar jarak dan culling akurat.
func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array, cell: Vector2i, distance: float, margin: float, _shadow: bool) -> void:
	var origin: Vector2 = _rect.position
	var center: Vector3 = Vector3(origin.x + (cell.x + 0.5) * CELL_SIZE, 0.0, origin.y + (cell.y + 0.5) * CELL_SIZE)
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		var xform: Transform3D = xforms[i]
		xform.origin -= center
		mm.set_instance_transform(i, xform)
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	node.multimesh = mm
	node.position = center
	_set_range(node, distance, margin)
	parent.add_child(node)


func _emit(parent: Node3D, mesh: Mesh, group: Dictionary, distance: float, margin: float, shadow: bool) -> void:
	for cell: Vector2i in group:
		_multimesh(parent, mesh, group[cell], cell, distance, margin, shadow)


func _collider(body: StaticBody3D, shape: Shape3D, pos: Vector3, yaw: float = 0.0) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	col.rotation.y = yaw
	body.add_child(col)


func _cyl(bottom: float, top: float, height: float, segments: int) -> CylinderMesh:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	return mesh


func _ball(segments: int, rings: int) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = segments
	mesh.rings = rings
	return mesh


func _box(size: Vector3) -> BoxMesh:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	return mesh


func _at(pos: Vector3, scl: Vector3 = Vector3.ONE, yaw: float = 0.0, tilt: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(scl), pos)


func _compose(parts: Array) -> ArrayMesh:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	for part: Array in parts:
		var xf: Transform3D = part[1]
		var color: Color = part[2]
		var arrays: Array = []
		if part[0] is Array:
			arrays = part[0]
		else:
			arrays = (part[0] as PrimitiveMesh).get_mesh_arrays()
		var painted: bool = arrays[Mesh.ARRAY_COLOR] != null
		var pv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var pn: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tri: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var base: int = verts.size()
		var nb: Basis = xf.basis.inverse().transposed()
		for i in range(pv.size()):
			verts.append(xf * pv[i])
			normals.append((nb * pn[i]).normalized())
			if painted:
				colors.append(arrays[Mesh.ARRAY_COLOR][i])
			else:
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


func _place(root: Node3D, mesh: Mesh, pos: Vector3, yaw: float, distance: float, _shadow: bool) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation.y = yaw
	_set_range(mi, distance, ROCK_MARGIN)
	root.add_child(mi)
	return mi


# x = tinggi terendah, y = tertinggi pada lingkaran berjari-jari radius.
func _height_span(c: Vector2, radius: float, world_seed: int, terrain: TerrainB) -> Vector2:
	var low: float = terrain.sample_height(c.x, c.y, world_seed)
	var high: float = low
	for i in range(8):
		var a: float = TAU * i / 8.0
		var h: float = terrain.sample_height(c.x + cos(a) * radius, c.y + sin(a) * radius, world_seed)
		low = minf(low, h)
		high = maxf(high, h)
	return Vector2(low, high)


func _pyramid_body(root: Node3D, solids: StaticBody3D, c: Vector2, half_base: float, tiers: int, tier_h: float, yaw: float, world_seed: int, terrain: TerrainB) -> void:
	if not _road_clear(c, half_base):
		return
	var span: Vector2 = _height_span(c, half_base, world_seed, terrain)
	var base_y: float = (span.x + span.y) * 0.5 - 0.5
	var sand_a: Color = Color(0.70, 0.55, 0.34)
	var sand_b: Color = Color(0.62, 0.47, 0.28)
	var parts: Array = []
	var foot_h: float = base_y - span.x + 2.0
	var foot: Vector3 = Vector3(half_base * 2.0 + 3.0, foot_h, half_base * 2.0 + 3.0)
	parts.append([_box(foot), _at(Vector3(0.0, -foot_h * 0.5, 0.0)), sand_b])
	for i in range(tiers):
		var w: float = half_base * 2.0 * (1.0 - float(i) / float(tiers))
		var size: Vector3 = Vector3(w, tier_h, w)
		var local: Vector3 = Vector3(0.0, (i + 0.5) * tier_h, 0.0)
		var shade: float = lerpf(0.70, 1.0, clampf(float(i) / 3.0, 0.0, 1.0))
		var tone: Color = sand_a if i % 2 == 0 else sand_b
		parts.append([_box(size), _at(local), Color(tone.r * shade, tone.g * shade, tone.b * shade)])
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = size
		_collider(solids, shape, Vector3(c.x, base_y, c.y) + local, yaw)
	var cap: CylinderMesh = _cyl(half_base / float(tiers) * 1.3, 0.0, tier_h * 1.4, 4)
	parts.append([cap, _at(Vector3(0.0, tiers * tier_h + tier_h * 0.7, 0.0), Vector3.ONE, PI * 0.25), Color(0.78, 0.61, 0.22)])
	# Pintu masuk gelap di sisi depan.
	parts.append([_box(Vector3(half_base * 0.18, tier_h * 1.3, 1.0)), _at(Vector3(0.0, tier_h * 0.65, half_base + 0.1)), Color(0.14, 0.09, 0.05)])
	var body: MeshInstance3D = _place(root, _compose(parts), Vector3(c.x, base_y, c.y), yaw, PYRAMID_RANGE, true)
	body.material_override = V609.surface_mat("sandstone", 0.95, 0.16)


func _guardian_mesh() -> ArrayMesh:
	var stone: Color = Color(0.60, 0.47, 0.30)
	var trim: Color = Color(0.22, 0.36, 0.52)
	var gold: Color = Color(0.76, 0.58, 0.20)
	return _compose([
		[_box(Vector3(5.0, 3.0, 8.0)), _at(Vector3(0.0, -0.3, 0.0)), Color(0.50, 0.39, 0.25)],
		[_box(Vector3(3.0, 2.2, 5.0)), _at(Vector3(0.0, 2.3, -0.8)), stone],
		[_box(Vector3(0.8, 0.7, 3.0)), _at(Vector3(-1.1, 1.55, 2.3)), stone],
		[_box(Vector3(0.8, 0.7, 3.0)), _at(Vector3(1.1, 1.55, 2.3)), stone],
		[_box(Vector3(2.4, 2.6, 1.6)), _at(Vector3(0.0, 3.9, 1.2)), stone],
		[_box(Vector3(2.8, 2.4, 0.8)), _at(Vector3(0.0, 5.5, 0.8)), trim],
		[_box(Vector3(1.7, 1.8, 1.6)), _at(Vector3(0.0, 5.8, 1.5)), stone],
		[_box(Vector3(1.9, 0.35, 1.8)), _at(Vector3(0.0, 6.85, 1.45)), gold],
		[_box(Vector3(0.35, 0.25, 0.1)), _at(Vector3(-0.4, 6.0, 2.33)), Color(0.10, 0.08, 0.06)],
		[_box(Vector3(0.35, 0.25, 0.1)), _at(Vector3(0.4, 6.0, 2.33)), Color(0.10, 0.08, 0.06)]
	])


# Posisi lokal (+Z = depan) diubah ke titik dunia di permukaan pasir.
func _local_ground(origin: Vector2, yaw: float, local: Vector2, world_seed: int, terrain: TerrainB) -> Vector3:
	var offset: Vector3 = Basis(Vector3.UP, yaw) * Vector3(local.x, 0.0, local.y)
	var x: float = origin.x + offset.x
	var z: float = origin.y + offset.z
	return Vector3(x, terrain.sample_height(x, z, world_seed), z)


func _build_pyramids(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var front: Vector2 = (_camp - _pyramid).normalized()
	var yaw: float = atan2(front.x, front.y)
	_pyramid_body(root, solids, _pyramid, 40.0, 12, 4.0, yaw, world_seed, terrain)
	for local: Vector2 in [Vector2(-68.0, -35.0), Vector2(68.0, -45.0)]:
		var p: Vector3 = _local_ground(_pyramid, yaw, local, world_seed, terrain)
		var half_base: float = 19.0 if local.x < 0.0 else 16.0
		_pyramid_body(root, solids, Vector2(p.x, p.z), half_base, 8, 3.0, yaw, world_seed, terrain)

	var stone: Color = Color(0.58, 0.45, 0.29)
	var dark: Color = Color(0.48, 0.36, 0.23)
	var guardian: ArrayMesh = _guardian_mesh()
	var statue_box: BoxShape3D = BoxShape3D.new()
	statue_box.size = Vector3(5.0, 7.0, 8.0)
	for x: float in [-15.0, 15.0]:
		var p: Vector3 = _local_ground(_pyramid, yaw, Vector2(x, 52.0), world_seed, terrain)
		if _road_clear(Vector2(p.x, p.z), 5.0):
			_place(root, guardian, p, yaw, LANDMARK_RANGE, true)
			_collider(solids, statue_box, p + Vector3(0.0, 3.5, 0.0), yaw)

	# Gerbang batu: celah 14 m, bisa diterbangi drone.
	var gate: Vector3 = _local_ground(_pyramid, yaw, Vector2(0.0, 68.0), world_seed, terrain)
	if _road_clear(Vector2(gate.x, gate.z), 12.0):
		var parts: Array = []
		var basis: Basis = Basis(Vector3.UP, yaw)
		var pylon: BoxShape3D = BoxShape3D.new()
		pylon.size = Vector3(5.0, 17.0, 5.0)
		for x: float in [-9.5, 9.5]:
			parts.append([_box(Vector3(5.0, 17.0, 5.0)), _at(Vector3(x, 5.5, 0.0)), stone])
			parts.append([_box(Vector3(6.0, 1.2, 6.0)), _at(Vector3(x, 14.4, 0.0)), dark])
			_collider(solids, pylon, gate + basis * Vector3(x, 5.5, 0.0), yaw)
		parts.append([_box(Vector3(26.0, 2.6, 4.0)), _at(Vector3(0.0, 16.2, 0.0)), dark])
		var lintel: BoxShape3D = BoxShape3D.new()
		lintel.size = Vector3(26.0, 2.6, 4.0)
		_collider(solids, lintel, gate + Vector3(0.0, 16.2, 0.0), yaw)
		var gate_node: MeshInstance3D = _place(root, _compose(parts), gate, yaw, LANDMARK_RANGE, true)
		gate_node.material_override = V609.surface_mat("sandstone", 0.95, 0.3)

	# Sepasang obelisk di belakang gerbang.
	for x: float in [-17.0, 17.0]:
		var foot: Vector3 = _local_ground(_pyramid, yaw, Vector2(x, 78.0), world_seed, terrain)
		if not _road_clear(Vector2(foot.x, foot.z), 3.0):
			continue
		var obelisk: ArrayMesh = _compose([
			[_box(Vector3(3.4, 1.6, 3.4)), _at(Vector3(0.0, 0.2, 0.0)), dark],
			[_cyl(1.25, 0.75, 13.0, 4), _at(Vector3(0.0, 7.5, 0.0), Vector3.ONE, PI * 0.25), stone],
			[_cyl(0.75, 0.0, 1.6, 4), _at(Vector3(0.0, 14.8, 0.0), Vector3.ONE, PI * 0.25), Color(0.78, 0.61, 0.22)]
		])
		var needle: MeshInstance3D = _place(root, obelisk, foot, yaw, LANDMARK_RANGE, false)
		needle.material_override = V609.surface_mat("sandstone", 0.9, 0.3)
		var needle_shape: BoxShape3D = BoxShape3D.new()
		needle_shape.size = Vector3(2.0, 15.0, 2.0)
		_collider(solids, needle_shape, foot + Vector3(0.0, 7.5, 0.0), yaw)

	# Reruntuhan pilar di kiri dan kanan jalur upacara.
	var heights: Array[float] = [7.0, 3.5, 5.5, 2.0]
	for i in range(8):
		var side: float = -1.0 if i % 2 == 0 else 1.0
		var row: int = i / 2
		var p: Vector3 = _local_ground(_pyramid, yaw, Vector2(side * 27.0, 44.0 + row * 9.0), world_seed, terrain)
		if not _road_clear(Vector2(p.x, p.z), 2.0):
			continue
		var tall: float = heights[(i + row) % 4]
		var pillar: ArrayMesh = _compose([
			[_box(Vector3(2.4, 1.6, 2.4)), _at(Vector3.ZERO), dark],
			[_cyl(0.8, 0.7, tall, 8), _at(Vector3(0.0, 0.8 + tall * 0.5, 0.0)), stone],
			[_box(Vector3(1.8, 0.8, 1.8)), _at(Vector3(side * 2.4, 0.2, 1.2), Vector3.ONE, 0.6, 0.25), stone]
		])
		var ruin: MeshInstance3D = _place(root, pillar, p, yaw, ROCK_RANGE, false)
		ruin.material_override = V609.surface_mat("sandstone", 0.95, 0.35)
		var shape: CylinderShape3D = CylinderShape3D.new()
		shape.radius = 0.8
		shape.height = tall
		_collider(solids, shape, p + Vector3(0.0, 0.8 + tall * 0.5, 0.0))


func _palm_mesh() -> ArrayMesh:
	var bark: Color = Color(0.46, 0.32, 0.18)
	var parts: Array = []
	var lean: Array[float] = [0.0, 0.25, 0.6, 1.1]
	for i in range(3):
		var mid: float = (lean[i] + lean[i + 1]) * 0.5
		var tilt: float = atan((lean[i + 1] - lean[i]) / 2.4)
		parts.append([_cyl(0.42 - i * 0.05, 0.36 - i * 0.05, 2.55, 6), _at(Vector3(0.0, 1.2 + i * 2.4, mid), Vector3.ONE, 0.0, tilt), bark])
	var crown: Vector3 = Vector3(0.0, 7.2, 1.1)
	for i in range(4):
		var a: float = TAU * i / 4.0 + 0.4
		parts.append([_ball(5, 3), _at(crown + Vector3(sin(a) * 0.45, -0.45, cos(a) * 0.45), Vector3(0.28, 0.4, 0.28)), Color(0.80, 0.45, 0.10)])
	return _add_fronds(_compose(parts), crown)


func _add_fronds(palm: ArrayMesh, crown: Vector3) -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(V609.palm_leaf_mat())
	var reach: Array[float] = [0.0, 1.5, 2.9, 4.0]
	var lift: Array[float] = [0.0, 0.75, 0.55, -0.45]
	for i in range(9):
		var a: float = TAU * i / 9.0
		var out: Vector3 = Vector3(sin(a), 0.0, cos(a))
		var across: Vector3 = Vector3(out.z, 0.0, -out.x) * 0.85
		var sag: float = 0.35 if i % 2 == 0 else 0.0
		for k in range(3):
			var p: Vector3 = crown + out * reach[k] + Vector3(0.0, lift[k] - sag * k / 3.0, 0.0)
			var q: Vector3 = crown + out * reach[k + 1] + Vector3(0.0, lift[k + 1] - sag * (k + 1) / 3.0, 0.0)
			var u0: float = float(k) / 3.0
			var u1: float = float(k + 1) / 3.0
			var corners: Array = [[p - across, Vector2(u0, 0.0)], [q - across, Vector2(u1, 0.0)], [q + across, Vector2(u1, 1.0)], [p + across, Vector2(u0, 1.0)]]
			for n: int in [0, 1, 2, 0, 2, 3]:
				st.set_normal(Vector3.UP)
				st.set_uv(corners[n][1])
				st.add_vertex(corners[n][0])
	return st.commit(palm)


func _build_oasis(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var c: Vector2 = _oasis
	if not _road_clear(c, OASIS_RADIUS + 3.0):
		return
	var samples: PackedFloat32Array = PackedFloat32Array()
	for ring: float in [0.0, 0.5, 1.0]:
		for i in range(8):
			var a: float = TAU * i / 8.0
			samples.append(terrain.sample_height(c.x + cos(a) * OASIS_RADIUS * ring, c.y + sin(a) * OASIS_RADIUS * ring, world_seed))
	samples.sort()
	var level: float = samples[int(samples.size() * 0.75)] + 0.25
	var floor_y: float = _height_span(c, OASIS_RADIUS + 8.0, world_seed, terrain).x - 1.0
	var depth: float = level - floor_y

	var bank: CylinderMesh = _cyl(OASIS_RADIUS + 2.0 + depth * 1.6, OASIS_RADIUS + 2.0, depth, 20)
	var bank_mesh: ArrayMesh = _compose([[bank, _at(Vector3(0.0, -depth * 0.5, 0.0)), Color(0.45, 0.48, 0.24)]])
	_place(root, bank_mesh, Vector3(c.x, level, c.y), 0.0, LANDMARK_RANGE, false)
	var water_mat: StandardMaterial3D = _mat(Color(0.14, 0.48, 0.70)).duplicate()
	water_mat.roughness = 0.18
	var water: CylinderMesh = _cyl(OASIS_RADIUS, OASIS_RADIUS, 0.1, 20)
	water.material = water_mat
	_place(root, water, Vector3(c.x, level + 0.08, c.y), 0.0, LANDMARK_RANGE, false)
	var damp_mat: StandardMaterial3D = _mat(Color(0.34, 0.25, 0.14)).duplicate()
	damp_mat.roughness = 0.35
	var damp: CylinderMesh = _cyl(OASIS_RADIUS + 1.9, OASIS_RADIUS + 1.9, 0.04, 20)
	damp.material = damp_mat
	_place(root, damp, Vector3(c.x, level + 0.03, c.y), 0.0, LANDMARK_RANGE, false)
	var pool: CylinderShape3D = CylinderShape3D.new()
	pool.radius = OASIS_RADIUS + 2.0
	pool.height = depth
	_collider(solids, pool, Vector3(c.x, level - depth * 0.5, c.y))

	var palms: Array = []
	var trunk: CylinderShape3D = CylinderShape3D.new()
	trunk.radius = 0.45
	trunk.height = 7.0
	for i in range(11):
		var a: float = TAU * i / 11.0 + rng.randf_range(-0.15, 0.15)
		var p: Vector2 = c + Vector2(cos(a), sin(a)) * rng.randf_range(OASIS_RADIUS + 3.0, OASIS_RADIUS + 10.0)
		if not _road_clear(p, 3.0):
			continue
		var y: float = terrain.sample_height(p.x, p.y, world_seed)
		if p.distance_to(c) < OASIS_RADIUS + 2.0 + maxf(level - y, 0.0) * 1.6:
			y = maxf(y, level - maxf(p.distance_to(c) - OASIS_RADIUS - 2.0, 0.0) / 1.6)
		var s: float = rng.randf_range(0.8, 1.2)
		palms.append(_at(Vector3(p.x, y - 0.2, p.y), Vector3.ONE * s, rng.randf() * TAU))
		_collider(solids, trunk, Vector3(p.x, y + 3.3, p.y))

	var grass: Array = []
	for i in range(90):
		var a: float = rng.randf() * TAU
		var p: Vector2 = c + Vector2(cos(a), sin(a)) * rng.randf_range(OASIS_RADIUS + 0.2, OASIS_RADIUS + 2.0)
		if _road_clear(p):
			grass.append(_at(Vector3(p.x, level - 0.05, p.y), Vector3.ONE * rng.randf_range(0.8, 1.6), rng.randf() * TAU))
	var stones: Array = []
	for i in range(18):
		var a: float = TAU * i / 18.0 + rng.randf_range(-0.1, 0.1)
		var p: Vector2 = c + Vector2(cos(a), sin(a)) * (OASIS_RADIUS + 0.3)
		var s: float = rng.randf_range(0.5, 1.4)
		if _road_clear(p, s):
			stones.append(_at(Vector3(p.x, level, p.y), Vector3(s, s * 0.6, s), rng.randf() * TAU))

	var cell: Vector2i = _cell_of(Vector3(c.x, 0.0, c.y))
	if not palms.is_empty():
		_multimesh(root, _palm_mesh(), palms, cell, CACTUS_RANGE, CACTUS_MARGIN, true)
	if not grass.is_empty():
		_multimesh(root, _grass_mesh(Color(0.28, 0.58, 0.18)), grass, cell, GRASS_RANGE, ROCK_MARGIN, false)
	if not stones.is_empty():
		var rock: ArrayMesh = _compose([[_ball(6, 3), _at(Vector3.ZERO), Color(0.52, 0.46, 0.38)]])
		_multimesh(root, rock, stones, cell, GRASS_RANGE, ROCK_MARGIN, false)


# arms: tiap entri Vector3(arah radian, tinggi siku, panjang lengan naik).
# Batang berusuk (punggung terang, alur gelap) dengan kubah di ujung. Alas di y = 0.
func _ribbed(radius: float, height: float) -> Array:
	var ridge: Color = Color(0.36, 0.55, 0.24)
	var groove: Color = Color(0.15, 0.32, 0.15)
	var segments: int = 16
	var profile: Array[Vector3] = [Vector3(radius, 0.0, 0.0), Vector3(radius * 0.95, height, 0.0)]
	for k in range(1, 5):
		var phi: float = PI * 0.5 * float(k) / 4.0
		profile.append(Vector3(radius * 0.95 * cos(phi), height + radius * 0.95 * sin(phi), phi))
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	for ring: Vector3 in profile:
		for s in range(segments):
			var a: float = TAU * s / segments
			var raised: bool = s % 2 == 0
			var r: float = ring.x * (1.14 if raised else 0.88)
			verts.append(Vector3(cos(a) * r, ring.y, sin(a) * r))
			normals.append(Vector3(cos(a) * cos(ring.z), sin(ring.z), sin(a) * cos(ring.z)))
			colors.append(ridge if raised else groove)
	for k in range(profile.size() - 1):
		for s in range(segments):
			var t: int = (s + 1) % segments
			var p: int = k * segments
			var q: int = p + segments
			indices.append_array(PackedInt32Array([p + s, p + t, q + t, p + s, q + t, q + s]))
	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_COLOR] = colors
	out[Mesh.ARRAY_INDEX] = indices
	return out


# arms: tiap entri Vector3(arah radian, tinggi siku, panjang lengan naik).
func _cactus_mesh(arms: Array, flower: Color) -> ArrayMesh:
	var green: Color = Color(0.24, 0.43, 0.19)
	var parts: Array = [
		[_ribbed(0.50, 5.0), _at(Vector3.ZERO), green],
		[_ball(5, 3), _at(Vector3(0.0, 5.55, 0.0), Vector3(0.20, 0.14, 0.20)), flower]
	]
	for arm: Vector3 in arms:
		var out: Vector3 = Vector3(sin(arm.x), 0.0, cos(arm.x))
		var elbow: Vector3 = out * 1.25 + Vector3(0.0, arm.y, 0.0)
		parts.append([_cyl(0.27, 0.27, 1.25, 6), _at(out * 0.62 + Vector3(0.0, arm.y, 0.0), Vector3.ONE, arm.x, PI * 0.5), green])
		parts.append([_ball(6, 3), _at(elbow, Vector3(0.31, 0.31, 0.31)), green])
		parts.append([_ribbed(0.28, arm.z), _at(elbow), green])
		parts.append([_ball(5, 3), _at(elbow + Vector3(0.0, arm.z + 0.3, 0.0), Vector3(0.13, 0.10, 0.13)), flower])
	return _compose(parts)


func _grass_mesh(color: Color = Color(0.72, 0.62, 0.30)) -> ArrayMesh:
	var parts: Array = []
	for i in range(5):
		var a: float = TAU * i / 5.0
		var pos: Vector3 = Vector3(cos(a) * 0.25, 0.45, sin(a) * 0.25)
		parts.append([_cyl(0.09, 0.0, 1.0, 3), _at(pos, Vector3.ONE, -a, 0.3), color])
	return _compose(parts)


func _scrub_mesh() -> ArrayMesh:
	return _compose([
		[_ball(5, 3), _at(Vector3(0.0, 0.5, 0.0), Vector3(1.0, 0.7, 1.0)), Color(0.45, 0.44, 0.22)],
		[_ball(5, 3), _at(Vector3(0.7, 0.35, 0.3), Vector3(0.65, 0.5, 0.65)), Color(0.55, 0.48, 0.25)]
	])


func _acacia_mesh() -> ArrayMesh:
	var bark: Color = Color(0.34, 0.24, 0.15)
	return _compose([
		[_cyl(0.4, 0.28, 3.8, 6), _at(Vector3(0.0, 1.9, 0.0)), bark],
		[_cyl(0.22, 0.14, 2.8, 5), _at(Vector3(0.0, 4.5, 0.8), Vector3.ONE, 0.0, 0.65), bark],
		[_cyl(0.22, 0.14, 2.8, 5), _at(Vector3(0.0, 4.5, -0.8), Vector3.ONE, PI, 0.65), bark],
		[_ball(8, 3), _at(Vector3(0.0, 6.0, 1.3), Vector3(3.4, 0.7, 3.4)), Color(0.36, 0.43, 0.17)],
		[_ball(7, 3), _at(Vector3(0.0, 6.6, -1.5), Vector3(2.7, 0.6, 2.7)), Color(0.42, 0.47, 0.20)]
	])


func _area_factor() -> float:
	return clampf(_rect.get_area() / (460.0 * 460.0), 1.0, 2.6)


func _build_cacti(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var meshes: Array[ArrayMesh] = [
		_cactus_mesh([Vector3(PI * 0.5, 2.4, 1.6), Vector3(-PI * 0.5, 3.1, 1.3)], Color(0.95, 0.45, 0.62)),
		_cactus_mesh([Vector3(PI * 0.5, 2.0, 2.2), Vector3(-PI * 0.5, 2.8, 1.8), Vector3(0.0, 3.5, 1.0)], Color(0.98, 0.95, 0.85)),
		_cactus_mesh([Vector3(-PI * 0.3, 2.7, 1.5)], Color(0.98, 0.72, 0.15))
	]
	var groups: Array[Dictionary] = [{}, {}, {}]
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.55
	shape.height = 5.0
	for i in range(int(CACTUS_COUNT * _area_factor())):
		var p: Vector2 = _random_spot(rng, 3.0)
		if p == Vector2.INF:
			continue
		var s: float = rng.randf_range(0.7, 1.6)
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed) - 0.2, p.y)
		# Satu varian per petak agar jumlah draw call tidak naik.
		var cell: Vector2i = _cell_of(pos)
		_group_add(groups[posmod(cell.x + cell.y, 3)], _at(pos, Vector3.ONE * s, rng.randf() * TAU))
		_collider(solids, shape, pos + Vector3(0.0, 2.5, 0.0))
	for i in range(3):
		_emit(root, meshes[i], groups[i], CACTUS_RANGE, CACTUS_MARGIN, true)


func _build_rocks(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var big: Dictionary = {}
	var small: Dictionary = {}
	for i in range(int(ROCK_COUNT * _area_factor())):
		var s: Vector3 = Vector3(rng.randf_range(1.0, 4.0), rng.randf_range(0.8, 5.0), rng.randf_range(1.0, 4.0))
		var p: Vector2 = _random_spot(rng, maxf(s.x, s.z))
		if p == Vector2.INF:
			continue
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed), p.y)
		var group: Dictionary = big if s.y > 2.5 else small
		_group_add(group, Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(s), pos))
		if s.y > 2.5:
			var shape: SphereShape3D = SphereShape3D.new()
			shape.radius = minf(s.x, s.z) * 0.8
			_collider(solids, shape, pos)
	var mesh: ArrayMesh = _compose([[_ball(6, 3), _at(Vector3.ZERO), Color(0.66, 0.29, 0.16)]])
	_emit(root, mesh, big, ROCK_RANGE, ROCK_MARGIN, true)
	_emit(root, mesh, small, ROCK_RANGE, ROCK_MARGIN, false)


func _build_savanna(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var width: float = 180.0 * maxf(_half / 1024.0, 1.0)
	var factor: float = _area_factor()
	var grass: Dictionary = {}
	var scrub: Dictionary = {}
	var acacia: Dictionary = {}
	var stones: Dictionary = {}
	var trunk: CylinderShape3D = CylinderShape3D.new()
	trunk.radius = 0.45
	trunk.height = 5.0
	for i in range(int(GRASS_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF:
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0:
			continue
		var s: float = rng.randf_range(0.7, 1.5)
		_group_add(grass, _at(Vector3(p.x, h - 0.05, p.y), Vector3.ONE * s, rng.randf() * TAU))
	for i in range(int(SCRUB_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF:
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0:
			continue
		var s: float = rng.randf_range(0.6, 1.4)
		_group_add(scrub, _at(Vector3(p.x, h - 0.1, p.y), Vector3.ONE * s, rng.randf() * TAU))
		if i % 3 == 0 and not _v3_blocked(Vector2(p.x + 2.5, p.y), 1.2) and _road_clear(Vector2(p.x + 2.5, p.y), 1.2):
			var q: float = rng.randf_range(0.3, 1.1)
			_group_add(stones, _at(Vector3(p.x + 2.5, terrain.sample_height(p.x + 2.5, p.y, world_seed), p.y), Vector3(q, q * 0.6, q), rng.randf() * TAU))
	for i in range(int(ACACIA_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF or not _road_clear(p, 6.0):
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0 or terrain.sample_normal(p.x, p.y, world_seed).y < 0.8:
			continue
		var s: float = rng.randf_range(0.8, 1.3)
		var pos: Vector3 = Vector3(p.x, h - 0.2, p.y)
		_group_add(acacia, _at(pos, Vector3.ONE * s, rng.randf() * TAU))
		_collider(solids, trunk, pos + Vector3(0.0, 2.5, 0.0))
	_emit(root, _grass_mesh(), grass, GRASS_RANGE, ROCK_MARGIN, false)
	_emit(root, _scrub_mesh(), scrub, ROCK_RANGE, ROCK_MARGIN, false)
	_emit(root, _acacia_mesh(), acacia, CACTUS_RANGE, CACTUS_MARGIN, true)
	var stone: ArrayMesh = _compose([[_ball(5, 3), _at(Vector3.ZERO), Color(0.60, 0.33, 0.20)]])
	_emit(root, stone, stones, GRASS_RANGE, ROCK_MARGIN, false)


func _solid_mesh(root: Node3D, solids: StaticBody3D, mesh: PrimitiveMesh, pos: Vector3, box: Vector3, color: Color) -> MeshInstance3D:
	mesh.material = _mat(color)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	root.add_child(mi)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = box
	_collider(solids, shape, pos)
	return mi


func _block(root: Node3D, solids: StaticBody3D, pos: Vector3, size: Vector3, color: Color, distance: float) -> MeshInstance3D:
	var node: MeshInstance3D = _solid_mesh(root, solids, _box(size), pos, size, color)
	_set_range(node, distance, ROCK_MARGIN)
	return node


# Mesa bertingkat dan lengkungan batu pada posisi relatif tetap di dalam gurun.
func _build_landmarks(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var red: Color = Color(0.62, 0.30, 0.17)
	var band: Color = Color(0.72, 0.42, 0.23)
	for uv: Vector2 in [Vector2(0.90, 0.55), Vector2(0.82, 0.80), Vector2(0.12, 0.48)]:
		var p: Vector2 = _rect.position + _rect.size * uv
		if not _is_free(p, 20.0) or absf(p.x) > _half - 30.0 or absf(p.y) > _half - 30.0:
			continue
		var y: float = terrain.sample_height(p.x, p.y, world_seed) - 4.0
		var widths: Array[float] = [34.0, 26.0, 20.0]
		var level: float = y
		for i in range(3):
			var size: Vector3 = Vector3(widths[i], 9.0, widths[i] * 0.75)
			_block(root, solids, Vector3(p.x, level + 4.5, p.y), size, red if i % 2 == 0 else band, LANDMARK_RANGE)
			level += 9.0
	for uv: Vector2 in [Vector2(0.90, 0.38), Vector2(0.45, 0.15), Vector2(0.42, 0.66)]:
		var p: Vector2 = _rect.position + _rect.size * uv
		if not _is_free(p, 17.0) or absf(p.x) > _half - 20.0 or absf(p.y) > _half - 20.0:
			continue
		var y: float = terrain.sample_height(p.x, p.y, world_seed) - 3.0
		# Celah 16 m, bisa diterbangi drone.
		for side: float in [-11.0, 11.0]:
			_block(root, solids, Vector3(p.x + side, y + 9.0, p.y), Vector3(6.0, 18.0, 7.0), red, LANDMARK_RANGE)
		_block(root, solids, Vector3(p.x, y + 20.0, p.y), Vector3(30.0, 4.5, 7.5), band, LANDMARK_RANGE)


func _build_camp(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var c: Vector2 = _camp
	var y: float = terrain.sample_height(c.x, c.y, world_seed)
	var spots: Array[Vector2] = [Vector2(-24, -18), Vector2(0, -24), Vector2(24, -18), Vector2(30, -2), Vector2(30, 16)]
	for o: Vector2 in spots:
		if not _road_clear(c + o, 4.0):
			continue
		var tent: PrismMesh = PrismMesh.new()
		tent.size = Vector3(10.0, 4.5, 12.0)
		var tent_node: MeshInstance3D = _solid_mesh(root, solids, tent, Vector3(c.x + o.x, y + 2.25, c.y + o.y), Vector3(8.0, 4.5, 12.0), Color(0.50, 0.47, 0.30))
		_set_range(tent_node, CACTUS_RANGE, CACTUS_MARGIN)
	# Menara komunikasi
	var steel: Color = Color(0.45, 0.46, 0.48)
	var mast: Vector3 = Vector3(c.x + 34.0, y, c.y - 32.0)
	_block(root, solids, mast + Vector3(0.0, 14.0, 0.0), Vector3(1.0, 28.0, 1.0), steel, LANDMARK_RANGE)
	for h: float in [16.0, 22.0, 27.0]:
		_block(root, solids, mast + Vector3(0.0, h, 0.0), Vector3(6.0, 0.3, 0.3), steel, CACTUS_RANGE)
	_block(root, solids, mast + Vector3(0.0, 28.6, 0.0), Vector3(1.2, 1.2, 1.2), Color(0.85, 0.12, 0.08), CACTUS_RANGE)
	_block(root, solids, mast + Vector3(-7.0, 1.5, 0.0), Vector3(6.0, 3.0, 5.0), Color(0.42, 0.40, 0.30), CACTUS_RANGE)
	# Peti dan drum persediaan
	for i in range(6):
		var pos: Vector3 = Vector3(c.x - 36.0 + (i % 3) * 2.4, y + 1.0 + floorf(i / 3.0) * 2.0, c.y - 30.0)
		_block(root, solids, pos, Vector3(2.0, 2.0, 2.0), Color(0.48, 0.34, 0.18), ROCK_RANGE)
	for i in range(4):
		var drum: CylinderMesh = _cyl(0.8, 0.8, 2.2, 8)
		var node: MeshInstance3D = _solid_mesh(root, solids, drum, Vector3(c.x + 18.0 + i * 2.0, y + 1.1, c.y - 32.0), Vector3(1.6, 2.2, 1.6), Color(0.28, 0.34, 0.22))
		_set_range(node, ROCK_RANGE, ROCK_MARGIN)
	# Lapangan target di utara camp, jauh dari ujung jalan.
	var tz: float = c.y - 48.0
	var rings: Array[Color] = [Color(0.95, 0.95, 0.95), Color(0.85, 0.08, 0.05), Color(1.0, 0.85, 0.1)]
	for i in range(5):
		var x: float = c.x - 24.0 + i * 12.0
		if not _road_clear(Vector2(x, tz), 2.0):
			continue
		var ty: float = terrain.sample_height(x, tz, world_seed)
		var post: BoxMesh = _box(Vector3(0.3, 2.0, 0.3))
		var post_node: MeshInstance3D = _solid_mesh(root, solids, post, Vector3(x, ty + 1.0, tz), post.size, Color(0.35, 0.22, 0.12))
		_set_range(post_node, ROCK_RANGE, ROCK_MARGIN)
		post_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for r in range(3):
			var w: float = 3.0 - r * 1.0
			var board: BoxMesh = _box(Vector3(w, w, 0.2 + r * 0.04))
			var board_node: MeshInstance3D = _solid_mesh(root, solids, board, Vector3(x, ty + 3.4, tz), board.size, rings[r])
			board_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_set_range(board_node, ROCK_RANGE, ROCK_MARGIN)


# Lapisan tanah mengikuti polyline jalan raya resmi di dalam gurun (tanpa jalan tambahan).
func _build_road(root: Node3D, world_seed: int, terrain: TerrainB) -> void:
	if not _layout_funcs.has("get_highways"):
		return
	var mat: StandardMaterial3D = _mat(Color(0.52, 0.37, 0.22)).duplicate()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	var quads: int = 0
	var lines: Array = _layout.call("get_highways")
	for raw_line: Variant in lines:
		var line := PackedVector2Array()
		if raw_line is Dictionary:
			var pts: Variant = raw_line.get("points", PackedVector2Array())
			if pts is PackedVector2Array:
				line = pts
			elif pts is Array:
				for pt: Variant in pts:
					if pt is Vector2:
						line.append(pt)
		elif raw_line is PackedVector2Array:
			line = raw_line
		if line.size() < 2:
			continue
		for s in range(line.size() - 1):
			var a: Vector2 = line[s]
			var b: Vector2 = line[s + 1]
			var steps: int = maxi(1, ceili(a.distance_to(b) / 4.0))
			var side: Vector2 = (b - a).normalized().orthogonal() * 4.0
			for k in range(steps):
				var p0: Vector2 = a.lerp(b, float(k) / steps)
				var p1: Vector2 = a.lerp(b, float(k + 1) / steps)
				var mid: Vector2 = (p0 + p1) * 0.5
				if not _rect.has_point(mid):
					continue
				if _layout_funcs.has("get_road_info"):
					var info: Dictionary = _layout.call("get_road_info", mid.x, mid.y)
					if not bool(info.get("is_dirt", false)):
						continue
				var v: Array[Vector3] = []
				for q: Vector2 in [p0 + side, p0 - side, p1 + side, p1 - side]:
					v.append(Vector3(q.x, maxf(terrain.sample_height(q.x, q.y, world_seed), 0.3) + 0.22, q.y))
				for n: int in [0, 1, 2, 1, 3, 2]:
					st.add_vertex(v[n])
				quads += 1
	if quads == 0:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "DirtRoad"
	mi.mesh = st.commit()
	mi.material_override = mat
	_set_range(mi, LANDMARK_RANGE, ROCK_MARGIN)
	root.add_child(mi)


func _tumbleweed_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var parts: Array = []
	for i in range(18):
		var twig: BoxMesh = _box(Vector3(0.05, 2.0, 0.05))
		var basis: Basis = Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		var shift: Vector3 = Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.3, 0.3), rng.randf_range(-0.3, 0.3))
		parts.append([twig, Transform3D(basis, shift), Color(0.55, 0.40, 0.20) if i % 2 == 0 else Color(0.66, 0.50, 0.27)])
	return _compose(parts)


func _build_air(root: Node3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var air: DesertAir = DesertAir.new()
	air.name = "DesertAir"
	air.area = _rect
	air.terrain = terrain
	air.world_seed = world_seed
	root.add_child(air)

	var mesh: ArrayMesh = _tumbleweed_mesh(rng)
	for i in range(TUMBLEWEED_COUNT):
		var x: float = rng.randf_range(_rect.position.x, _rect.end.x)
		var z: float = rng.randf_range(_rect.position.y, _rect.end.y)
		var radius: float = rng.randf_range(0.6, 1.2)
		var weed: MeshInstance3D = MeshInstance3D.new()
		weed.mesh = mesh
		weed.scale = Vector3.ONE * radius
		weed.position = Vector3(x, terrain.sample_height(x, z, world_seed) + radius, z)
		weed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_set_range(weed, ROCK_RANGE, ROCK_MARGIN)
		air.add_child(weed)
		air.weeds.append(weed)
		air.speeds.append(rng.randf_range(3.5, 7.0))
		air.radii.append(radius)

	var puff_mat: StandardMaterial3D = StandardMaterial3D.new()
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	puff_mat.billboard_keep_scale = true
	puff_mat.vertex_color_use_as_albedo = true
	var puff: QuadMesh = QuadMesh.new()
	puff.size = Vector2(0.22, 0.22)
	puff.material = puff_mat
	var fade: Gradient = Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	fade.colors = PackedColorArray([Color(0.72, 0.58, 0.38, 0.0), Color(0.72, 0.58, 0.38, 0.4), Color(0.72, 0.58, 0.38, 0.0)])
	var dust: CPUParticles3D = CPUParticles3D.new()
	dust.mesh = puff
	dust.amount = 70
	dust.lifetime = 3.0
	dust.preprocess = 2.0
	dust.local_coords = false
	dust.emitting = false
	dust.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	dust.emission_box_extents = Vector3(24.0, 3.0, 24.0)
	dust.direction = Vector3(air.wind.x, 0.05, air.wind.y)
	dust.spread = 8.0
	dust.gravity = Vector3.ZERO
	dust.initial_velocity_min = 5.0
	dust.initial_velocity_max = 9.0
	dust.scale_amount_min = 0.6
	dust.scale_amount_max = 1.6
	dust.color_ramp = fade
	_set_range(dust, 140.0, ROCK_MARGIN)
	air.add_child(dust)
	air.dust = dust
