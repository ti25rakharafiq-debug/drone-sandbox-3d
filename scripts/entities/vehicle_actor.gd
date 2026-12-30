class_name VehicleActor
extends CharacterBody3D
## Mobil/motor yang bisa dihancurkan. File ini juga memuat helper prosedural
## (static) dan kelas Creature yang dipakai manager NPC & satwa.

const LAYER_VEHICLE := 8
const FX_SCRIPT = preload("res://scripts/combat/explosion_fx.gd")
const RAM_MIN_DAMAGE := 8.0
const RAM_MIN_IMPULSE := 1.5
const SMOKE_VIEW_RANGE := 180.0
const LANE := 3.0
const GRAVITY := 18.0
const VIEW_RANGE := 260.0
const VEHICLE_VIEW_RANGE := 320.0
const WHEEL_VIEW_RANGE := 160.0
const LIGHT_VIEW_RANGE := 170.0
const RIDER_VIEW_RANGE := 180.0
const SENSE_INTERVAL := 0.15
const FAR_DISTANCE := 240.0
const FAR_INTERVAL := 0.25
const BEHIND_TICK := 0.4
const FAR_TICK := 0.066
const V605_RIDE := 0.1 # V6_05: tinggi visual di atas overlay jalan
const V605_SHADOW_RANGE := 70.0
const STATS := {
	"motorcycle": {"hp": 35.0, "points": 100, "half_len": 1.1, "roof": 1.35},
	"car": {"hp": 70.0, "points": 150, "half_len": 2.1, "roof": 1.35},
	"suv": {"hp": 80.0, "points": 160, "half_len": 2.1, "roof": 1.75},
	"van": {"hp": 90.0, "points": 170, "half_len": 2.4, "roof": 1.75},
	"bus": {"hp": 150.0, "points": 240, "half_len": 4.2, "roof": 2.6},
	"truck": {"hp": 130.0, "points": 220, "half_len": 3.3, "roof": 2.3},
	"mil_truck": {"hp": 160.0, "points": 300, "half_len": 3.3, "roof": 2.3},
	"mil_jeep": {"hp": 100.0, "points": 250, "half_len": 2.1, "roof": 1.6},
}

const GLASS := Color(0.16, 0.30, 0.42)
const DARK := Color(0.07, 0.07, 0.08)
const CHROME := Color(0.74, 0.76, 0.80)
const HEAD := Color(1.0, 0.96, 0.78)
const TAIL := Color(0.95, 0.04, 0.03)
const PLATE := Color(0.93, 0.93, 0.90)
const OLIVE := Color(0.26, 0.31, 0.15)
const CANVAS := Color(0.42, 0.40, 0.25)
const PAINTS: Array[Color] = [
	Color(0.80, 0.07, 0.08), Color(0.07, 0.24, 0.70), Color(0.92, 0.93, 0.94),
	Color(0.10, 0.11, 0.13), Color(0.60, 0.63, 0.67), Color(0.95, 0.66, 0.05),
	Color(0.06, 0.48, 0.34), Color(0.90, 0.34, 0.05),
]

static var _mats: Dictionary = {}
static var _batch_mats: Dictionary = {}
static var _mesh_cache: Dictionary = {}
static var _rig: Variant = null
static var _rig_next_msec := 0
static var _burnt_mat: StandardMaterial3D

# ---------------------------------------------------------------- helper ---
static func mat(color: Color, glow: bool = false) -> StandardMaterial3D:
	var key := color.to_html() + str(glow)
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.7
		if color.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if glow:
			m.emission_enabled = true
			m.emission = color
		_mats[key] = m
	return _mats[key]

static func part(parent: Node3D, mesh: PrimitiveMesh, pos: Vector3, color: Color, glow: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mesh.material = mat(color, glow)
	mi.mesh = mesh
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = VIEW_RANGE
	parent.add_child(mi)
	return mi

static func box(parent: Node3D, size: Vector3, pos: Vector3, color: Color, glow: bool = false) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return part(parent, m, pos, color, glow)

static func ball(parent: Node3D, radius: float, pos: Vector3, color: Color) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 8
	m.rings = 4
	return part(parent, m, pos, color)

static func pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n

static func shape(body: CollisionObject3D, size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	cs.position = pos
	body.add_child(cs)

static func burnt_material() -> StandardMaterial3D:
	if _burnt_mat == null:
		_burnt_mat = StandardMaterial3D.new()
		_burnt_mat.albedo_color = Color(0.06, 0.055, 0.05)
		_burnt_mat.roughness = 0.96
	return _burnt_mat

static func char_meshes(node: Node, burnt: bool) -> void:
	if node is MeshInstance3D and not node.has_meta("V6_05_keep"):
		node.material_override = burnt_material() if burnt else null
	for c in node.get_children():
		char_meshes(c, burnt)

# --------------------------------------------- BiomeLayout & FX opsional ---
## Dimuat dinamis supaya file ini tetap bisa di-parse walau file akun lain belum ada.
const LAYOUT_PATH := "res://scripts/world/biome_layout.gd"
const FX_PATH := "res://scripts/combat/explosion_fx.gd"

static var _scripts: Dictionary = {}
static var _fx_log: Dictionary = {}

static func opt_script(path: String) -> GDScript:
	if not _scripts.has(path):
		_scripts[path] = load(path) if ResourceLoader.exists(path) else null
	return _scripts[path]

static func has_static(script: GDScript, method: String) -> bool:
	if script == null:
		return false
	for info: Dictionary in script.get_script_method_list():
		if info["name"] == method:
			return true
	return false

static func layout_const(key: String, fallback: Variant) -> Variant:
	var script := opt_script(LAYOUT_PATH)
	if script == null:
		return fallback
	return script.get_script_constant_map().get(key, fallback)

static func layout_weight(x: float, z: float, key: String) -> float:
	var script := opt_script(LAYOUT_PATH)
	if not has_static(script, "get_weights"):
		return 0.0
	var weights: Variant = script.call("get_weights", x, z)
	return float(weights.get(key, 0.0)) if weights is Dictionary else 0.0

## Panggil static ExplosionFx bila tersedia. Tiap jenis dibatasi 4 kali per
## 250 ms agar ledakan massal tidak menjatuhkan FPS.
static func fx(method: String, args: Array) -> bool:
	var script := opt_script(FX_PATH)
	if not has_static(script, method):
		return false
	var parent: Node = args[0]
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		return false
	var now := Time.get_ticks_msec()
	var recent: Array = _fx_log.get(method, [])
	recent = recent.filter(func(stamp: int) -> bool: return now - stamp < 250)
	_fx_log[method] = recent
	if recent.size() >= 4:
		return true
	recent.append(now)
	script.callv(method, args)
	return true

# ------------------------------------------------- forward-view bubble ---
static var _v39_rig: Node
static var _v39_rig_ms := 0

static func _find_rig(from: Node) -> Node:
	if is_instance_valid(_v39_rig) and _v39_rig.is_inside_tree():
		return _v39_rig
	var now := Time.get_ticks_msec()
	if now < _v39_rig_ms:
		return null
	_v39_rig_ms = now + 1000
	var n: Node = from.get_viewport().get_camera_3d()
	while n != null:
		if n.has_method("is_in_forward_cone"):
			_v39_rig = n
			return n
		n = n.get_parent()
	var grouped := from.get_tree().get_first_node_in_group("camera_rig")
	if grouped != null and grouped.has_method("is_in_forward_cone"):
		_v39_rig = grouped
		return grouped
	return null

## true bila posisi ada di depan kamera. Tidak pernah dipakai untuk menyembunyikan mesh.
static func in_view(from: Node, world_pos: Vector3, max_dist: float = 420.0) -> bool:
	var cam := from.get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_squared_to(world_pos) < 625.0:
		return true
	var now := Time.get_ticks_msec()
	if not is_instance_valid(_rig) and now >= _rig_next_msec:
		_rig_next_msec = now + 500
		_rig = _find_rig(from)
	if is_instance_valid(_rig):
		return bool(_rig.call("is_in_forward_cone", world_pos, max_dist, -0.2))
	if cam == null:
		return true
	var rel := world_pos - cam.global_position
	var dist := rel.length()
	if dist > max_dist:
		return false
	return (-cam.global_basis.z).dot(rel / dist) > -0.2

# --------------------------------------------------------- mesh batching ---
class MeshBatch:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	func add(arrays: Array, xform: Transform3D, color: Color) -> void:
		var src_v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var src_n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var src_i: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var base := verts.size()
		for i in src_v.size():
			verts.append(xform * src_v[i])
			normals.append((xform.basis * src_n[i]).normalized())
			colors.append(color)
		for idx in src_i:
			indices.append(base + idx)

	## Sisi empat dengan normal dipaksa keluar dari pusat bentuk.
	func add_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, center: Vector3, color: Color) -> void:
		var n := (b - a).cross(c - a)
		if n.length_squared() < 0.000001:
			n = (c - a).cross(d - a)
		if n.length_squared() < 0.000001:
			return
		n = n.normalized()
		var outward := n
		if outward.dot((a + b + c + d) * 0.25 - center) < 0.0:
			outward = -outward
		var base := verts.size()
		# Godot: muka depan searah jarum jam (cross berlawanan dengan normal luar)
		var order: Array = [a, b, c, d] if n.dot(outward) < 0.0 else [a, d, c, b]
		for p: Vector3 in order:
			verts.append(p)
			normals.append(outward)
			colors.append(color)
		for k: int in [0, 1, 2, 0, 2, 3]:
			indices.append(base + k)

	## Balok meruncing/miring. Bawah: z bz0..bz1, lebar bw, tinggi by.
	## Atas: z tz0..tz1, lebar tw, tinggi ty0 (depan) dan ty1 (belakang).
	func hull(bz0: float, bz1: float, by: float, bw: float, tz0: float, tz1: float, ty0: float, ty1: float, tw: float, color: Color) -> void:
		var b0 := Vector3(-bw * 0.5, by, bz0)
		var b1 := Vector3(bw * 0.5, by, bz0)
		var b2 := Vector3(bw * 0.5, by, bz1)
		var b3 := Vector3(-bw * 0.5, by, bz1)
		var t0 := Vector3(-tw * 0.5, ty0, tz0)
		var t1 := Vector3(tw * 0.5, ty0, tz0)
		var t2 := Vector3(tw * 0.5, ty1, tz1)
		var t3 := Vector3(-tw * 0.5, ty1, tz1)
		var c := (b0 + b1 + b2 + b3 + t0 + t1 + t2 + t3) / 8.0
		add_quad(b0, b1, b2, b3, c, color)
		add_quad(t0, t1, t2, t3, c, color)
		add_quad(b0, b1, t1, t0, c, color)
		add_quad(b1, b2, t2, t1, c, color)
		add_quad(b2, b3, t3, t2, c, color)
		add_quad(b3, b0, t0, t3, c, color)

	func box(size: Vector3, pos: Vector3, color: Color, pitch: float = 0.0) -> void:
		var m := BoxMesh.new()
		m.size = size
		add(m.get_mesh_arrays(), Transform3D(Basis(Vector3.RIGHT, pitch), pos), color)

	## Silinder dengan sumbu melintang (X), untuk ban dan velg.
	func disc(radius: float, width: float, pos: Vector3, color: Color, segments: int = 12) -> void:
		var m := CylinderMesh.new()
		m.top_radius = radius
		m.bottom_radius = radius
		m.height = width
		m.radial_segments = segments
		m.rings = 0
		add(m.get_mesh_arrays(), Transform3D(Basis(Vector3.BACK, PI * 0.5), pos), color)

	func sphere(radius: float, pos: Vector3, color: Color) -> void:
		var m := SphereMesh.new()
		m.radius = radius
		m.height = radius * 2.0
		m.radial_segments = 8
		m.rings = 4
		add(m.get_mesh_arrays(), Transform3D(Basis(), pos), color)

	func commit(mesh: ArrayMesh, material: Material) -> void:
		if verts.is_empty():
			return
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)

## Material bersama untuk mesh gabungan; warna diambil dari vertex color.
static func batch_material(kind: String) -> StandardMaterial3D:
	if not _batch_mats.has(kind):
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.roughness = 0.7
		if kind == "glass":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		elif kind == "glow":
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		elif kind == "veh_body":
			m.roughness = 0.3
			m.metallic = 0.2
		elif kind == "veh_matte":
			m.roughness = 0.85
		elif kind == "veh_glow":
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_color = Color(1.3, 1.3, 1.3)
		elif kind == "veh_glass":
			# kaca opak mengilap: tanpa biaya sorting transparansi
			m.roughness = 0.08
			m.metallic = 0.65
		_batch_mats[kind] = m
	return _batch_mats[kind]

## Gabungkan semua MeshInstance3D anak langsung: bodi (solid + kaca) jadi satu
## mesh, lampu jadi satu mesh lain dengan jarak tampil sendiri.
static func batch_static(parent: Node3D, body_range: float, glow_range: float) -> void:
	var groups: Dictionary = {}
	for child in parent.get_children():
		var mi := child as MeshInstance3D
		if mi == null or not (mi.mesh is PrimitiveMesh):
			continue
		var primitive := mi.mesh as PrimitiveMesh
		var src := primitive.material as StandardMaterial3D
		if src == null:
			continue
		var kind := "solid"
		if src.emission_enabled:
			kind = "glow"
		elif src.albedo_color.a < 1.0:
			kind = "glass"
		if not groups.has(kind):
			groups[kind] = MeshBatch.new()
		var batch: MeshBatch = groups[kind]
		batch.add(primitive.get_mesh_arrays(), mi.transform, src.albedo_color)
		parent.remove_child(mi)
		mi.free()
	var body := ArrayMesh.new()
	for kind: String in ["solid", "glass"]:
		if groups.has(kind):
			var batch: MeshBatch = groups[kind]
			batch.commit(body, batch_material(kind))
	if body.get_surface_count() > 0:
		_add_batched(parent, body, body_range)
	if groups.has("glow"):
		var glow := ArrayMesh.new()
		var glow_batch: MeshBatch = groups["glow"]
		glow_batch.commit(glow, batch_material("glow"))
		_add_batched(parent, glow, glow_range)

static func _add_batched(parent: Node3D, mesh: ArrayMesh, view_range: float) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = view_range
	parent.add_child(mi)

## Tinggi cadangan sesuai Kontrak Global: kota Y=2, base militer Y=4.
static func default_height(x: float, z: float) -> float:
	if absf(x) <= 248.0 and absf(z) <= 248.0:
		return 2.0
	var base: Variant = layout_const("MILITARY_RECT", Rect2(510, 272, 612, 612))
	if base is Rect2 and base.has_point(Vector2(x, z)):
		return 4.0
	return 0.0

static func perf_ms(key: String, t0: int) -> void:
	var d: Dictionary = Engine.get_meta("perf_ms", {})
	d[key] = float(Time.get_ticks_usec() - t0) / 1000.0
	Engine.set_meta("perf_ms", d)

static func ground(height_fn: Callable, x: float, z: float) -> float:
	if height_fn.is_valid():
		var value: Variant = height_fn.call(x, z)
		if (value is float or value is int) and is_finite(value):
			return float(value)
	return default_height(x, z)

static func emit_destroyed(from: Node, type: String, pos: Vector3, points: int) -> void:
	var bus := from.get_node_or_null("/root/EventBus")
	if bus and bus.has_signal("entity_destroyed"):
		bus.emit_signal("entity_destroyed", type, pos, points)

static func result(hit: bool, destroyed: bool, type: String, points: int, zone: String) -> Dictionary:
	return {"hit": hit, "destroyed": destroyed, "entity_type": type, "points": points, "armor_zone": zone}

static func find_drone(from: Node) -> Node3D:
	for g in ["drone", "player_drone", "player"]:
		var n := from.get_tree().get_first_node_in_group(g)
		if n is Node3D:
			return n
	return null

## Referensi drone yang dicari ulang paling sering tiap 0.5 detik.
class DroneCache:
	var _drone: Node3D = null
	var _next_msec := 0

	func fetch(from: Node) -> Node3D:
		var now := Time.get_ticks_msec()
		if now >= _next_msec:
			_next_msec = now + 500
			_drone = VehicleActor.find_drone(from)
		if is_instance_valid(_drone) and _drone.is_inside_tree():
			return _drone
		return null

# ------------------------------------------------- basis NPC & satwa -------
class Creature extends StaticBody3D:
	var entity_type := "wildlife"
	var points := 50
	var zone := "body"
	var is_destroyed := false
	var kill_damage := 5.0
	var rest_offset := 0.3
	var respawn_delay := 8.0
	var height_fn := Callable()
	var panic_time := 0.0
	var threat := Vector3.ZERO
	var vel := Vector3.ZERO
	var spin := Vector3.ZERO
	var timer := 0.0

	func _init() -> void:
		collision_layer = 32
		collision_mask = 0
		add_to_group("damageable")

	func panic(from: Vector3, seconds: float = 4.0) -> void:
		threat = from
		panic_time = maxf(panic_time, seconds)

	func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
		if is_destroyed:
			return {"hit": false, "destroyed": false, "entity_type": entity_type, "points": 0, "armor_zone": zone}
		panic(hit_pos)
		if damage < kill_damage and impulse.length() < 3.0:
			return {"hit": true, "destroyed": false, "entity_type": entity_type, "points": 0, "armor_zone": zone}
		is_destroyed = true
		timer = respawn_delay
		vel = impulse.limit_length(16.0) + Vector3(0, 5, 0)
		spin = Vector3(randf_range(-8, 8), randf_range(-4, 4), randf_range(-8, 8))
		# nonaktifkan tabrakan supaya drone tidak nyangkut di bangkai
		set_deferred("collision_layer", 0)
		var bus := get_node_or_null("/root/EventBus")
		if bus and bus.has_signal("entity_destroyed"):
			bus.emit_signal("entity_destroyed", entity_type, global_position, points)
		return {"hit": true, "destroyed": true, "entity_type": entity_type, "points": points, "armor_zone": zone}

	## Terpental menjauhi pusat ledakan. true bila korban jatuh oleh ledakan ini.
	func blast(origin: Vector3, force: float, damage: float) -> bool:
		if is_destroyed:
			return false
		panic(origin, 6.0)
		if damage < kill_damage:
			return false
		is_destroyed = true
		timer = respawn_delay
		var away := global_position - origin
		away.y = 0.0
		if away.length_squared() < 0.01:
			away = Vector3.RIGHT.rotated(Vector3.UP, randf() * TAU)
		vel = away.normalized() * clampf(force * 0.6, 3.0, 16.0)
		vel.y = clampf(force * 0.45, 4.0, 12.0)
		spin = Vector3(randf_range(-9, 9), randf_range(-5, 5), randf_range(-9, 9))
		set_physics_process(true)
		set_deferred("collision_layer", 0)
		VehicleActor.emit_destroyed(self, entity_type, global_position, points)
		return true

	func set_fade(amount: float) -> void:
		for mi in find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).transparency = amount

	func _physics_process(delta: float) -> void:
		if not is_destroyed:
			panic_time = maxf(panic_time - delta, 0.0)
			alive_update(delta)
			return
		timer -= delta
		vel.y -= 18.0 * delta
		position += vel * delta
		rotation += spin * delta
		var g := rest_offset + VehicleActor.ground(height_fn, position.x, position.z)
		if position.y < g:
			position.y = g
			vel = Vector3(vel.x * 0.6, absf(vel.y) * 0.3, vel.z * 0.6)
			spin *= 0.5
		if timer <= 0.0:
			revive()

	func revive() -> void:
		is_destroyed = false
		panic_time = 0.0
		vel = Vector3.ZERO
		spin = Vector3.ZERO
		rotation = Vector3.ZERO
		collision_layer = 32
		respawn()

	func alive_update(_delta: float) -> void:
		pass

	func respawn() -> void:
		pass

# -------------------------------------------------------------- kendaraan --
var vehicle_type := "car"
var hp := 70.0
var max_hp := 70.0
var is_destroyed := false
var neighbors: Array = []
var height_fn := Callable()
var roads_x: Array = []
var roads_z: Array = []
## Diisi TrafficManager agar semua kendaraan berbagi satu cache drone.
var drone_provider := Callable()
## Dipanggil setelah respawn dari bangkai (streaming ulang oleh manager).
var respawn_hook := Callable()

var _own_drone_cache: DroneCache
var _node := Vector2i.ZERO
var _dir := Vector2i(1, 0)
var _next_dir := Vector2i(1, 0)
var _target := Vector3.ZERO
var _speed := 0.0
var _cruise := 11.0
var _road_mult := 1.0
var _half_len := 2.1
var _wheel_r := 0.42
var _sense_t := 0.0
var _ground_t := 0.0
var _view_t := 0.0
var _acc := 0.0
var _seen := true
var _far := false
var _gap := INF
var _stuck := 0.0
var _ignore := 0.0
var _spin := Vector3.ZERO
var _timer := 0.0
var _wheels: Array[Node3D] = []
var _visual: Node3D
var _rider: Node3D
var _rider_vel := Vector3.ZERO
var _smoke: CPUParticles3D
var _fire: CPUParticles3D
## Loop lajur tertutup (jalan raya/patroli). Kosong = berkeliling di grid jalan.
var _path: Array[Vector3] = []
var _path_i := 0
var _parked := false
var _park_pos := Vector3.ZERO
var _park_yaw := 0.0
var _resting := false
var _scorched := false

func configure(type: String, xs: Array, zs: Array, h: Callable) -> void:
	vehicle_type = type
	roads_x = xs
	roads_z = zs
	height_fn = h
	if not STATS.has(type):
		vehicle_type = "car"
	max_hp = STATS[vehicle_type]["hp"]
	_half_len = STATS[vehicle_type]["half_len"]
	match vehicle_type:
		"motorcycle":
			_cruise = randf_range(10.0, 16.0)
		"car", "suv":
			_cruise = randf_range(8.0, 13.0)
		"van":
			_cruise = randf_range(8.0, 11.0)
		_:
			_cruise = randf_range(6.0, 9.0)
	collision_layer = LAYER_VEHICLE
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("vehicles")
	_visual = pivot(self, Vector3.ZERO)
	_build_visual()
	match vehicle_type:
		"motorcycle":
			shape(self, Vector3(0.8, 1.8, 2.2), Vector3(0, 0.95, 0))
		"van":
			shape(self, Vector3(2.2, 2.2, 4.8), Vector3(0, 1.2, 0))
		"bus":
			shape(self, Vector3(2.6, 3.0, 8.4), Vector3(0, 1.65, 0))
		"truck", "mil_truck":
			shape(self, Vector3(2.5, 2.8, 6.6), Vector3(0, 1.55, 0))
		"suv", "mil_jeep":
			shape(self, Vector3(2.1, 1.8, 4.2), Vector3(0, 1.0, 0))
		_:
			shape(self, Vector3(2.0, 1.5, 4.2), Vector3(0, 0.85, 0))
	respawn()

func set_cruise(value: float) -> void:
	_cruise = value

# ---------------------------------------------------------------- visual ---
## Mesh di-cache per jenis+warna sehingga puluhan kendaraan berbagi geometri.
func _build_visual() -> void:
	var idx := randi() % PAINTS.size()
	if vehicle_type == "mil_truck" or vehicle_type == "mil_jeep":
		idx = 0
	var key := "%s_%d" % [vehicle_type, idx]
	if not _mesh_cache.has(key):
		var body := MeshBatch.new()
		var glass := MeshBatch.new()
		var lamp := MeshBatch.new()
		var paint: Color = PAINTS[idx]
		match vehicle_type:
			"motorcycle":
				_design_motorcycle(body, lamp, paint)
			"van":
				_design_van(body, glass, lamp, paint)
			"bus":
				_design_bus(body, glass, lamp, paint)
			"truck":
				_design_truck(body, glass, lamp, paint, false)
			"mil_truck":
				_design_truck(body, glass, lamp, OLIVE, true)
			"mil_jeep":
				_design_jeep(body, glass, lamp)
			_:
				_design_car(body, glass, lamp, paint, vehicle_type == "suv")
		var body_mesh := ArrayMesh.new()
		var military := vehicle_type == "mil_truck" or vehicle_type == "mil_jeep"
		body.commit(body_mesh, batch_material("veh_matte" if military else "veh_body"))
		glass.commit(body_mesh, batch_material("veh_glass"))
		var glow_mesh := ArrayMesh.new()
		lamp.commit(glow_mesh, batch_material("veh_glow"))
		_mesh_cache[key] = [body_mesh, glow_mesh]
	var meshes: Array = _mesh_cache[key]
	_add_batched(_visual, meshes[0], VEHICLE_VIEW_RANGE)
	_add_batched(_visual, meshes[1], LIGHT_VIEW_RANGE)
	_lamps = _visual.get_child(_visual.get_child_count() - 1) as MeshInstance3D
	_visual.position.y = V605_RIDE
	_v605_add_shadow()
	match vehicle_type:
		"motorcycle":
			_axle(0.0, 0.36, -0.78, 0.14)
			_axle(0.0, 0.36, 0.78, 0.18)
			_build_rider(idx)
		"bus":
			for z: float in [-2.8, 2.7]:
				_axle(1.15, 0.52, z, 0.34)
		"truck", "mil_truck":
			for z: float in [-2.4, 0.9, 2.3]:
				_axle(1.1, 0.5, z, 0.36)
		"van":
			for z: float in [-1.55, 1.55]:
				_axle(0.98, 0.44, z, 0.3)
		"mil_jeep":
			for z: float in [-1.35, 1.35]:
				_axle(0.98, 0.48, z, 0.34)
		_:
			for z: float in [-1.35, 1.35]:
				_axle(0.92, 0.42, z, 0.28)

# V6_05: contact shadow murah (satu quad, mesh dan tekstur dipakai bersama).
var _v605_shadow: MeshInstance3D

func _v605_add_shadow() -> void:
	var key := "v605_shadow_%s" % vehicle_type
	if not _mesh_cache.has(key):
		if not _mesh_cache.has("v605_shadow_mat"):
			var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
			for y in 64:
				for x in 64:
					var u: float = absf((x + 0.5) / 32.0 - 1.0)
					var v: float = absf((y + 0.5) / 32.0 - 1.0)
					var edge: float = pow(pow(u, 4.0) + pow(v, 4.0), 0.25)
					img.set_pixel(x, y, Color(0, 0, 0, 0.55 * (1.0 - smoothstep(0.5, 1.0, edge))))
			img.generate_mipmaps()
			var m := StandardMaterial3D.new()
			m.albedo_texture = ImageTexture.create_from_image(img)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_mesh_cache["v605_shadow_mat"] = m
		var plane := PlaneMesh.new()
		var wide := 1.3 if vehicle_type == "motorcycle" else 2.8
		plane.size = Vector2(wide, _half_len * 2.0 + 0.7)
		plane.material = _mesh_cache["v605_shadow_mat"]
		_mesh_cache[key] = plane
	_v605_shadow = MeshInstance3D.new()
	_v605_shadow.mesh = _mesh_cache[key]
	_v605_shadow.position.y = 0.04
	_v605_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_v605_shadow.visibility_range_end = V605_SHADOW_RANGE
	_v605_shadow.set_meta("V6_05_keep", true)
	_visual.add_child(_v605_shadow)

## Satu poros (roda kiri-kanan) = satu mesh berputar. track 0 = roda tunggal motor.
func _axle(track: float, radius: float, z: float, width: float) -> void:
	_wheel_r = radius
	var key := "wheel_%.2f_%.2f_%.2f" % [track, radius, width]
	if not _mesh_cache.has(key):
		var batch := MeshBatch.new()
		var sides: Array = [0.0] if track == 0.0 else [-track, track]
		for x: float in sides:
			batch.disc(radius, width, Vector3(x, 0, 0), DARK)
			batch.disc(radius * 0.62, width + 0.02, Vector3(x, 0, 0), CHROME, 10)
			batch.box(Vector3(width + 0.04, radius * 1.1, 0.07), Vector3(x, 0, 0), DARK)
			batch.box(Vector3(width + 0.04, radius * 1.1, 0.07), Vector3(x, 0, 0), DARK, PI * 0.5)
			batch.disc(radius * 0.16, width + 0.06, Vector3(x, 0, 0), CHROME, 8)
		var mesh := ArrayMesh.new()
		batch.commit(mesh, batch_material("veh_body"))
		_mesh_cache[key] = mesh
	var node := pivot(_visual, Vector3(0, radius, z))
	_add_batched(node, _mesh_cache[key], WHEEL_VIEW_RANGE)
	_wheels.append(node)

## Lampu depan, lampu rem, bumper, gril, dan plat.
func _face(body: MeshBatch, lamp: MeshBatch, half_w: float, half_len: float, y: float) -> void:
	for sx: float in [-1.0, 1.0]:
		lamp.box(Vector3(0.38, 0.16, 0.06), Vector3(sx * half_w * 0.68, y, -half_len - 0.02), HEAD)
		lamp.box(Vector3(0.34, 0.16, 0.06), Vector3(sx * half_w * 0.72, y, half_len + 0.02), TAIL)
	for end: float in [-1.0, 1.0]:
		body.box(Vector3(half_w * 2.04, 0.22, 0.18), Vector3(0, y - 0.27, end * (half_len - 0.02)), DARK)
		body.box(Vector3(0.48, 0.13, 0.03), Vector3(0, y - 0.25, end * (half_len + 0.085)), PLATE)
	body.box(Vector3(half_w * 0.8, 0.2, 0.05), Vector3(0, y - 0.01, -half_len - 0.005), DARK)
	body.box(Vector3(half_w * 0.82, 0.03, 0.06), Vector3(0, y + 0.02, -half_len - 0.01), CHROME)

func _mirrors(body: MeshBatch, x: float, y: float, z: float, color: Color) -> void:
	for sx: float in [-1.0, 1.0]:
		body.box(Vector3(0.16, 0.05, 0.06), Vector3(sx * (x - 0.08), y - 0.05, z), DARK)
		body.box(Vector3(0.12, 0.17, 0.2), Vector3(sx * (x + 0.04), y, z), color)

func _design_car(body: MeshBatch, glass: MeshBatch, lamp: MeshBatch, paint: Color, suv: bool) -> void:
	body.hull(-2.0, 2.0, 0.38, 1.86, -2.05, 2.05, 0.8, 0.84, 1.92, paint)
	body.hull(-2.0, -0.9, 0.8, 1.86, -1.9, -0.9, 0.86, 0.99, 1.72, paint)
	body.box(Vector3(1.95, 0.14, 1.7), Vector3(0, 0.44, 0), DARK)
	var roof_y := 1.78 if suv else 1.48
	var rear_b := 2.02 if suv else 1.35
	var rear_t := 1.88 if suv else 0.85
	glass.hull(-0.95, rear_b, 0.83, 1.78, -0.4, rear_t, roof_y, roof_y, 1.5, GLASS)
	body.hull(-0.44, rear_t + 0.03, roof_y, 1.52, -0.36, rear_t - 0.04, roof_y + 0.09, roof_y + 0.09, 1.4, paint)
	body.hull(0.2, 0.32, 0.83, 1.8, 0.2, 0.32, roof_y + 0.01, roof_y + 0.01, 1.52, paint)
	if suv:
		body.hull(1.3, 1.45, 0.83, 1.8, 1.3, 1.45, roof_y + 0.01, roof_y + 0.01, 1.52, paint)
		for sx: float in [-0.55, 0.55]:
			body.box(Vector3(0.07, 0.07, 1.9), Vector3(sx, roof_y + 0.15, 0.7), DARK)
	else:
		body.hull(1.3, 2.03, 0.82, 1.84, 1.3, 1.97, 1.03, 0.97, 1.7, paint)
	# V6_05: lengkung roda, side skirt, pilar kaca
	for sx: float in [-0.97, 0.97]:
		for z: float in [-1.35, 1.35]:
			body.box(Vector3(0.06, 0.1, 1.04), Vector3(sx, 0.9, z), DARK)
		body.box(Vector3(0.05, 0.14, 1.6), Vector3(sx, 0.46, 0.0), DARK)
	body.hull(-0.96, -0.86, 0.83, 1.8, -0.43, -0.34, roof_y + 0.01, roof_y + 0.01, 1.52, paint)
	_mirrors(body, 0.98, 1.05, -0.72, paint)
	_face(body, lamp, 0.95, 2.06, 0.7)

func _design_jeep(body: MeshBatch, glass: MeshBatch, lamp: MeshBatch) -> void:
	body.hull(-2.0, 2.0, 0.48, 1.9, -2.02, 2.02, 1.02, 1.02, 1.9, OLIVE)
	body.hull(-1.98, -0.7, 1.02, 1.5, -1.9, -0.7, 1.14, 1.24, 1.36, OLIVE)
	glass.hull(-0.7, 0.3, 1.02, 1.76, -0.5, 0.3, 1.66, 1.66, 1.62, GLASS)
	body.hull(-0.55, 0.36, 1.66, 1.68, -0.52, 0.34, 1.76, 1.76, 1.56, OLIVE)
	body.hull(0.3, 1.95, 1.02, 1.82, 0.34, 1.9, 1.62, 1.55, 1.5, CANVAS)
	for sx: float in [-0.99, 0.99]:
		for z: float in [-1.35, 1.35]:
			body.box(Vector3(0.24, 0.1, 1.05), Vector3(sx, 1.03, z), DARK)
	body.disc(0.4, 0.26, Vector3(0.45, 1.05, 2.14), DARK)
	body.box(Vector3(0.04, 1.3, 0.04), Vector3(-0.82, 1.9, 1.75), DARK)
	body.box(Vector3(0.7, 0.04, 0.5), Vector3(0, 1.79, -0.1), PLATE)
	_mirrors(body, 0.98, 1.3, -0.6, OLIVE)
	_face(body, lamp, 0.95, 2.05, 0.82)

func _design_van(body: MeshBatch, glass: MeshBatch, lamp: MeshBatch, paint: Color) -> void:
	body.hull(-2.35, 2.35, 0.42, 2.06, -2.38, 2.36, 1.18, 1.18, 2.12, paint)
	glass.hull(-2.36, 2.3, 1.18, 2.1, -1.75, 2.28, 1.92, 1.92, 1.96, GLASS)
	body.hull(-1.78, 2.33, 1.92, 2.0, -1.65, 2.28, 2.14, 2.14, 1.82, paint)
	for z: float in [-0.75, 0.55]:
		body.box(Vector3(2.07, 0.76, 0.13), Vector3(0, 1.55, z), paint)
	body.box(Vector3(2.08, 0.76, 0.9), Vector3(0, 1.55, 1.85), paint)
	body.box(Vector3(0.9, 0.06, 2.6), Vector3(0, 2.17, 0.4), PLATE)
	_mirrors(body, 1.12, 1.4, -1.85, DARK)
	_face(body, lamp, 1.05, 2.38, 0.82)

func _design_bus(body: MeshBatch, glass: MeshBatch, lamp: MeshBatch, paint: Color) -> void:
	body.hull(-4.15, 4.15, 0.45, 2.48, -4.18, 4.18, 1.4, 1.4, 2.5, paint)
	glass.hull(-4.17, 4.16, 1.4, 2.46, -4.02, 4.1, 2.4, 2.4, 2.42, GLASS)
	body.hull(-4.05, 4.14, 2.4, 2.48, -3.85, 4.0, 2.85, 2.85, 2.3, paint)
	for i in 6:
		body.box(Vector3(2.47, 1.0, 0.12), Vector3(0, 1.9, -2.7 + 1.3 * i), paint)
	body.box(Vector3(2.52, 0.16, 8.2), Vector3(0, 1.12, 0), PLATE)
	for z: float in [-1.6, 1.6]:
		body.box(Vector3(1.6, 0.22, 1.5), Vector3(0, 2.96, z), CHROME)
	lamp.box(Vector3(1.5, 0.22, 0.05), Vector3(0, 2.6, -4.0), Color(1.0, 0.65, 0.1))
	_mirrors(body, 1.3, 2.0, -3.85, DARK)
	_face(body, lamp, 1.24, 4.18, 0.9)

func _design_truck(body: MeshBatch, glass: MeshBatch, lamp: MeshBatch, paint: Color, military: bool) -> void:
	body.box(Vector3(1.8, 0.28, 6.3), Vector3(0, 0.75, 0.05), DARK)
	body.hull(-3.2, -1.5, 0.82, 2.3, -3.22, -1.5, 1.85, 1.85, 2.32, paint)
	glass.hull(-3.2, -1.55, 1.85, 2.24, -2.92, -1.57, 2.45, 2.45, 2.12, GLASS)
	body.hull(-2.98, -1.5, 2.45, 2.2, -2.85, -1.52, 2.62, 2.62, 2.0, paint)
	body.box(Vector3(2.26, 0.62, 0.3), Vector3(0, 2.15, -1.65), paint)
	body.box(Vector3(0.08, 0.6, 0.08), Vector3(0, 2.15, -3.07), paint, 0.44)
	if military:
		body.box(Vector3(2.4, 0.6, 4.2), Vector3(0, 1.2, 0.95), paint)
		body.hull(-1.1, 3.0, 1.5, 2.36, -1.1, 3.0, 2.45, 2.45, 2.3, CANVAS)
		body.hull(-1.1, 3.0, 2.45, 2.3, -1.05, 2.95, 2.78, 2.78, 1.4, CANVAS)
		for z: float in [-0.5, 0.95, 2.4]:
			body.box(Vector3(2.4, 1.0, 0.08), Vector3(0, 1.98, z), paint)
		body.box(Vector3(0.9, 0.03, 0.9), Vector3(0, 2.8, 0.95), PLATE)
	else:
		body.box(Vector3(2.45, 1.9, 4.2), Vector3(0, 1.9, 0.95), PLATE)
		for z: float in [-0.6, 0.4, 1.4, 2.4]:
			body.box(Vector3(2.49, 1.8, 0.07), Vector3(0, 1.9, z), CHROME)
		body.box(Vector3(2.48, 0.3, 4.22), Vector3(0, 1.5, 0.95), paint)
	_mirrors(body, 1.22, 2.1, -2.95, DARK)
	_face(body, lamp, 1.15, 3.2, 1.12)

func _design_motorcycle(body: MeshBatch, lamp: MeshBatch, paint: Color) -> void:
	body.box(Vector3(0.26, 0.26, 0.7), Vector3(0, 0.46, 0.02), DARK)
	body.hull(-0.42, 0.14, 0.6, 0.34, -0.3, 0.1, 0.94, 0.9, 0.22, paint)
	body.box(Vector3(0.28, 0.11, 0.66), Vector3(0, 0.82, 0.43), DARK)
	body.hull(0.55, 0.92, 0.68, 0.22, 0.7, 1.02, 0.88, 0.92, 0.14, paint)
	body.hull(-0.72, -0.42, 0.66, 0.34, -0.66, -0.46, 1.08, 1.04, 0.2, paint)
	for sx: float in [-0.11, 0.11]:
		body.box(Vector3(0.06, 0.82, 0.07), Vector3(sx, 0.68, -0.68), CHROME, 0.34)
	body.box(Vector3(0.78, 0.05, 0.05), Vector3(0, 1.12, -0.52), DARK)
	for sx: float in [-0.36, 0.36]:
		body.box(Vector3(0.12, 0.08, 0.04), Vector3(sx, 1.25, -0.52), CHROME)
	body.box(Vector3(0.11, 0.11, 0.8), Vector3(0.22, 0.4, 0.62), CHROME)
	body.box(Vector3(0.2, 0.05, 0.42), Vector3(0, 0.76, -0.8), paint)
	body.box(Vector3(0.22, 0.14, 0.03), Vector3(0, 0.66, 1.06), PLATE)
	lamp.box(Vector3(0.18, 0.14, 0.06), Vector3(0, 0.95, -0.74), HEAD)
	lamp.box(Vector3(0.14, 0.08, 0.05), Vector3(0, 0.85, 1.02), TAIL)

func _build_rider(idx: int) -> void:
	_rider = pivot(_visual, Vector3(0, 0.95, 0.15))
	var key := "rider_%d" % idx
	if not _mesh_cache.has(key):
		var batch := MeshBatch.new()
		var shirt: Color = PAINTS[(idx + 3) % PAINTS.size()]
		var helmet: Color = PAINTS[idx]
		batch.box(Vector3(0.44, 0.62, 0.28), Vector3(0, 0.32, -0.02), shirt, -0.3)
		batch.sphere(0.2, Vector3(0, 0.82, -0.18), helmet)
		batch.box(Vector3(0.26, 0.09, 0.08), Vector3(0, 0.83, -0.35), GLASS)
		for sx: float in [-0.16, 0.16]:
			batch.box(Vector3(0.15, 0.16, 0.55), Vector3(sx, 0.0, -0.18), DARK)
			batch.box(Vector3(0.13, 0.48, 0.14), Vector3(sx, -0.24, -0.44), DARK)
			batch.box(Vector3(0.14, 0.1, 0.24), Vector3(sx, -0.5, -0.48), DARK)
			batch.box(Vector3(0.1, 0.1, 0.58), Vector3(sx * 1.8, 0.38, -0.36), shirt, -0.3)
		var mesh := ArrayMesh.new()
		batch.commit(mesh, batch_material("veh_body"))
		_mesh_cache[key] = mesh
	_add_batched(_rider, _mesh_cache[key], RIDER_VIEW_RANGE)

# ------------------------------------------------------------------ rute ---
func _valid(n: Vector2i) -> bool:
	return n.x >= 0 and n.y >= 0 and n.x < roads_x.size() and n.y < roads_z.size()

func _choose_dir(at: Vector2i, incoming: Vector2i) -> Vector2i:
	var left := Vector2i(incoming.y, -incoming.x)
	var right := Vector2i(-incoming.y, incoming.x)
	var options: Array[Vector2i] = []
	for d: Vector2i in [incoming, incoming, left, right]:
		if _valid(at + d):
			options.append(d)
	if options.is_empty():
		return -incoming
	return options[randi() % options.size()]

func _lane_offset(d: Vector2i) -> Vector3:
	return Vector3(-d.y, 0, d.x) * LANE

func _corner(n: Vector2i, d_in: Vector2i, d_out: Vector2i) -> Vector3:
	var p := Vector3(float(roads_x[n.x]), 0, float(roads_z[n.y])) + _lane_offset(d_in)
	if d_in.x * d_out.x + d_in.y * d_out.y == 0:
		p += _lane_offset(d_out)
	return p

static func _offset_line(line: Array[Vector3]) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var count := line.size()
	for i in count:
		var d_in: Vector3 = (line[i] - line[i - 1]).normalized() if i > 0 else (line[1] - line[0]).normalized()
		var d_out: Vector3 = (line[i + 1] - line[i]).normalized() if i < count - 1 else d_in
		var n1 := Vector3(-d_in.z, 0, d_in.x)
		var side := n1 + Vector3(-d_out.z, 0, d_out.x)
		side = side.normalized() if side.length_squared() > 0.01 else n1
		out.append(line[i] + side * (LANE / maxf(side.dot(n1), 0.5)))
	return out

## Ubah polyline jalan menjadi loop dua lajur (pergi lajur kanan, pulang lajur kanan).
static func make_lane_loop(points: Array) -> Array[Vector3]:
	var clean: Array[Vector3] = []
	for p: Variant in points:
		var v: Vector3 = p
		v.y = 0.0
		if clean.is_empty() or clean[clean.size() - 1].distance_to(v) > 2.0:
			clean.append(v)
	var out: Array[Vector3] = []
	if clean.size() < 2:
		return out
	out.append_array(_offset_line(clean))
	clean.reverse()
	out.append_array(_offset_line(clean))
	return out

## Pasang rute jalan penghubung/pinggiran; kendaraan berputar di lajur kanan.
func set_route(points: Array) -> void:
	set_loop(make_lane_loop(points))

## Loop titik lajur siap pakai (patroli).
func set_loop(points: Array) -> void:
	assign_loop(points)
	if _path.size() >= 2:
		respawn()

func assign_loop(points: Array) -> void:
	_path.assign(points)

func set_parked(at: Vector3, yaw: float) -> void:
	_parked = true
	_park_pos = Vector3(at.x, ground(height_fn, at.x, at.z), at.z)
	_park_yaw = yaw
	respawn()

func is_parked() -> bool:
	return _parked

func place_on_route(index: int, t: float) -> void:
	var count := _path.size()
	if count < 2:
		return
	_path_i = posmod(index, count)
	var from: Vector3 = _path[posmod(_path_i - 1, count)]
	_target = _path[_path_i]
	var at := from.lerp(_target, t)
	_place(at, _target - from)
	_update_road_mult()

func place_on_grid(start: Vector2i, d: Vector2i, t: float) -> void:
	_path.clear()
	_road_mult = 1.0
	_dir = d
	_node = start + d
	_next_dir = _choose_dir(_node, _dir)
	_target = _corner(_node, _dir, _next_dir)
	var from := Vector3(float(roads_x[start.x]), 0, float(roads_z[start.y])) + _lane_offset(_dir)
	_place(from.lerp(_target, t), Vector3(float(d.x), 0, float(d.y)))

func _place(at: Vector3, heading: Vector3) -> void:
	position = Vector3(at.x, ground(height_fn, at.x, at.z), at.z)
	rotation = Vector3(0, atan2(-heading.x, -heading.z), 0)
	_speed = _cruise * 0.6
	_gap = INF
	_stuck = 0.0
	_acc = 0.0
	_view_t = 0.0

func respawn() -> void:
	is_destroyed = false
	hp = max_hp
	_timer = 0.0
	_speed = 0.0
	_stuck = 0.0
	_ignore = 0.0
	_gap = INF
	_acc = 0.0
	_view_t = 0.0
	_sense_t = randf() * SENSE_INTERVAL
	_ground_t = randf() * FAR_INTERVAL
	velocity = Vector3.ZERO
	rotation = Vector3.ZERO
	collision_layer = LAYER_VEHICLE
	collision_mask = 0
	add_to_group("damageable")
	_resting = false
	_scorched = false
	if _visual:
		char_meshes(_visual, false)
	if _v605_shadow:
		_v605_shadow.visible = true
	if _smoke:
		_smoke.emitting = false
		_fire.emitting = false
		_aim_particles()
	if _rider:
		_rider.top_level = false
		_rider.transform = Transform3D(Basis(), Vector3(0, 0.95, 0.15))
	if _parked:
		position = _park_pos
		rotation.y = _park_yaw
		return
	if _path.size() >= 2:
		_respawn_on_path()
		return
	if roads_x.size() < 2 or roads_z.size() < 2:
		return
	for _attempt in 12:
		var start := Vector2i(randi() % roads_x.size(), randi() % roads_z.size())
		var dirs: Array[Vector2i] = []
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if _valid(start + d):
				dirs.append(d)
		var pick: Vector2i = dirs[randi() % dirs.size()]
		place_on_grid(start, pick, randf_range(0.1, 0.8))
		_speed = 0.0
		if _is_clear(8.0):
			break

func _respawn_on_path() -> void:
	for _attempt in 12:
		place_on_route(randi() % _path.size(), randf_range(0.05, 0.9))
		_speed = 0.0
		if _is_clear(8.0):
			break

func _update_road_mult() -> void:
	_road_mult = 1.0
	var script := opt_script(LAYOUT_PATH)
	if not _scripts.has("road_info"):
		_scripts["road_info"] = script if has_static(script, "get_road_info") else null
	if _scripts["road_info"] == null:
		return
	var info: Variant = script.call("get_road_info", position.x, position.z)
	if info is Dictionary and bool(info.get("is_dirt", false)):
		_road_mult = 0.7

## Ambil titik tujuan berikutnya. false bila kendaraan harus respawn.
func _advance_target() -> bool:
	if _path.size() >= 2:
		_path_i = (_path_i + 1) % _path.size()
		_target = _path[_path_i]
		_update_road_mult()
		return true
	_node += _next_dir
	_dir = _next_dir
	if not _valid(_node):
		respawn()
		return false
	_next_dir = _choose_dir(_node, _dir)
	_target = _corner(_node, _dir, _next_dir)
	return true

func _is_clear(dist: float) -> bool:
	for o in neighbors:
		if o != self and is_instance_valid(o) and position.distance_to(o.position) < dist:
			return false
	return true

## Jarak bumper ke bumper ke kendaraan terdekat di depan.
func _blocked_ahead(fwd: Vector3) -> float:
	var nearest := INF
	for o in neighbors:
		if o == self or not is_instance_valid(o) or o.is_destroyed:
			continue
		var rel: Vector3 = o.position - position
		if rel.length_squared() > 484.0:
			continue
		var along := rel.dot(fwd)
		if along > 0.0 and (rel - fwd * along).length() < 1.8:
			var bumper: float = along - _half_len - o._half_len
			if bumper < 12.0:
				nearest = minf(nearest, bumper)
	return nearest

func _is_far() -> bool:
	var drone: Node3D = null
	if drone_provider.is_valid():
		drone = drone_provider.call()
	else:
		if _own_drone_cache == null:
			_own_drone_cache = DroneCache.new()
		drone = _own_drone_cache.fetch(self)
	return drone != null and global_position.distance_squared_to(drone.global_position) > FAR_DISTANCE * FAR_DISTANCE

## Di belakang kamera hanya tick AI/roda yang diturunkan (2.5 Hz), mesh tetap tampil.
static var _lod_cam: Camera3D
static var _lod_cam_msec: int = 0
var _lod_acc: float = 0.0

var tm_acc := randf() * 0.5
var _tm_shown := true
var _lamps: MeshInstance3D

func tm_can_sleep() -> bool:
	return _resting and (_rider == null or _rider_vel == Vector3.ZERO)

func tm_wreck(step: float) -> void:
	_tumble(step)

## Gerak ringan untuk tier menengah: tanpa sensor, slope, atau roda.
func tm_glide(step: float) -> void:
	if _parked:
		return
	var to := _target - position
	to.y = 0.0
	var dist := to.length()
	var travel := _cruise * _road_mult * step
	if dist > travel:
		var dir := to / dist
		position += dir * travel
		rotation = Vector3(0, atan2(-dir.x, -dir.z), 0)
	else:
		position.x = _target.x
		position.z = _target.z
		_advance_target()
	position.y = ground(height_fn, position.x, position.z)

func tm_detail(on: bool) -> void:
	if on == _tm_shown:
		return
	_tm_shown = on
	if _lamps != null:
		_lamps.visible = on
	for w in _wheels:
		w.visible = on
	if _rider != null:
		for c in _rider.get_children():
			c.visible = on

func tm_step(step: float, seen: bool, far: bool) -> void:
	if _parked:
		return
	_seen = seen
	_far = far
	_drive(step)

func _physics_process(delta: float) -> void:
	_physics_full(delta)


func _physics_full(delta: float) -> void:
	if is_destroyed:
		_tumble(delta)
		return
	if _parked:
		return
	_drive(delta)

func _drive(delta: float) -> void:
	var to := _target - position
	to.y = 0.0
	var fwd := to.normalized() if to.length_squared() > 0.01 else -basis.z
	var cruise := _cruise * _road_mult
	var want := cruise
	_ignore = maxf(_ignore - delta, 0.0)
	_sense_t -= delta
	if _sense_t <= 0.0:
		_sense_t = FAR_INTERVAL if _far else SENSE_INTERVAL
		_gap = _blocked_ahead(fwd)
	elif _gap < INF:
		_gap -= _speed * delta
	if _ignore <= 0.0 and _gap < INF:
		want = cruise * clampf((_gap - 0.8) / 7.0, 0.0, 1.0)
	# cegah deadlock di persimpangan
	_stuck = _stuck + delta if want < 0.5 else 0.0
	if _stuck > 3.0:
		_ignore = 1.5
		_stuck = 0.0
	_speed = move_toward(_speed, want, (20.0 if want < _speed else 6.0) * delta)
	# sisa jarak diteruskan ke waypoint berikutnya agar tick lambat tidak melenceng
	var remaining := _speed * delta
	for _n in 4:
		to = _target - position
		to.y = 0.0
		var dist := to.length()
		if dist > maxf(remaining, 0.4):
			fwd = to / dist
			position += fwd * remaining
			break
		position.x = _target.x
		position.z = _target.z
		remaining = maxf(remaining - dist, 0.0)
		if not _advance_target():
			return
	var near := _seen and not _far
	_ground_t -= delta
	var due := _ground_t <= 0.0
	if due:
		_ground_t = 0.1 if near else FAR_INTERVAL
		position.y = ground(height_fn, position.x, position.z)
	rotation.y = lerp_angle(rotation.y, atan2(-fwd.x, -fwd.z), minf(delta * 9.0, 1.0))
	if near and due:
		var ahead := position + fwd * _half_len
		var behind := position - fwd * _half_len
		var slope := atan2(ground(height_fn, ahead.x, ahead.z) - ground(height_fn, behind.x, behind.z), _half_len * 2.0)
		rotation.x = lerp_angle(rotation.x, clampf(slope, -0.35, 0.35), 0.6)
	if _seen and not _far:
		for w in _wheels:
			w.rotate_x(-_speed * delta / _wheel_r)

# ---------------------------------------------------------------- damage ---
func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
	if is_destroyed:
		return result(false, false, "vehicle", 0, "wreck")
	var local := to_local(hit_pos)
	var zone := "side"
	var multiplier := 1.0
	if local.y > float(STATS[vehicle_type]["roof"]):
		zone = "rider" if vehicle_type == "motorcycle" else "roof"
		multiplier = 1.3
	elif local.z < -_half_len * 0.48:
		zone = "front"
		multiplier = 0.85
	elif local.z > _half_len * 0.48:
		zone = "rear"
		multiplier = 1.1
	var kind := source_type.to_lower()
	# Tabrakan langsung drone: selalu cukup untuk menghancurkan, berapa pun hp-nya
	var ram: bool = "kinetic" in kind and (damage >= RAM_MIN_DAMAGE or impulse.length() >= RAM_MIN_IMPULSE)
	if ram:
		hp = 0.0
	else:
		hp -= maxf(damage, 0.0) * multiplier
	if hp > 0.0:
		if hp < max_hp * 0.5:
			_ensure_particles()
			_smoke.emitting = true
		_speed *= 0.4
		return result(true, false, "vehicle", 0, zone)
	var points: int = STATS[vehicle_type]["points"]
	_destroy(impulse, true)
	_blast_fx()
	emit_destroyed(self, "vehicle", global_position, points)
	return result(true, true, "vehicle", points, zone)

## Hook ledakan (payload / tabrakan keras). Mengembalikan 1 bila kendaraan
## terkena (rusak atau hancur) oleh panggilan ini, selain itu 0.
func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
	if damage <= 0.0 and force <= 0.0:
		return 0
	var away := global_position - blast_origin
	away.y = 0.0
	if away.length_squared() < 0.01:
		away = global_basis.x
		away.y = 0.0
	away = away.normalized()
	if is_destroyed:
		# bangkai masih bisa terdorong, tanpa poin tambahan
		velocity = (velocity + away * force * 0.3 + Vector3.UP * force * 0.2).limit_length(20.0)
		_spin += Vector3(randf_range(-2, 2), randf_range(-2, 2), randf_range(-2, 2))
		_resting = false
		return 0
	hp -= maxf(damage, 0.0)
	if hp > 0.0:
		_ensure_particles()
		_smoke.emitting = hp < max_hp * 0.5
		_speed *= 0.3
		return 1
	var points: int = STATS[vehicle_type]["points"]
	_destroy(away * clampf(force * 0.5, 2.0, 13.0), true)
	_blast_fx()
	emit_destroyed(self, "vehicle", global_position, points)
	return 1

func _blast_fx() -> void:
	var host := get_parent()
	var at := global_position + Vector3.UP
	var size := clampf(_half_len / 2.1, 0.6, 1.5)
	var floor_at := Vector3(global_position.x, ground(height_fn, global_position.x, global_position.z), global_position.z)
	FX_SCRIPT.spawn_target_blast(host, at, "vehicle", size)
	FX_SCRIPT.spawn_scorch_decal(host, floor_at, _half_len + 1.0)
	FX_SCRIPT.spawn_smoke_column(host, at, 8.0, size)

## Arah asap & api tetap ke atas, di tengah atas bodi, walau bodi terbalik.
func _aim_particles() -> void:
	var inv := basis.orthonormalized().inverse()
	var half_h := float(STATS[vehicle_type]["roof"]) * 0.5
	var top := Vector3(0, half_h, 0) + inv * Vector3(0, half_h * 0.8, 0)
	for p: CPUParticles3D in [_smoke, _fire]:
		p.direction = inv * Vector3.UP
		p.position = top

func _destroy(impulse: Vector3, explosive: bool) -> void:
	is_destroyed = true
	hp = 0.0
	_timer = randf_range(24.0, 26.0)
	_resting = false
	_scorched = false
	var boost := 1.5 if explosive else 1.0
	velocity = (impulse * boost).limit_length(20.0) + Vector3(0, 7.0 * boost, 0)
	_spin = Vector3(randf_range(-6, 6), randf_range(-5, 5), randf_range(-6, 6)) * boost
	set_deferred("collision_layer", 0)
	char_meshes(_visual, true)
	if _v605_shadow:
		_v605_shadow.visible = false
	_ensure_particles()
	_aim_particles()
	_smoke.emitting = true
	_fire.emitting = true
	if _rider:
		var where := _rider.global_transform
		_rider.top_level = true
		_rider.global_transform = where
		_rider_vel = velocity * 0.6 + Vector3(randf_range(-4, 4), 6.0, randf_range(-4, 4))

func _tumble(delta: float) -> void:
	_timer -= delta
	if not _resting:
		velocity.y -= GRAVITY * delta
		position += velocity * delta
		rotation += _spin * delta
		# tinggi pivot mengikuti posisi bodi: tegak, miring, atau terbalik
		var up := basis.y.normalized().y
		var lift := maxf(-up, 0.0) * float(STATS[vehicle_type]["roof"]) + (1.0 - absf(up)) * 1.1
		var g := ground(height_fn, position.x, position.z) + lift
		if position.y <= g:
			position.y = g
			velocity = Vector3(velocity.x * 0.65, absf(velocity.y) * 0.35, velocity.z * 0.65)
			_spin *= 0.55
			if not _scorched:
				_scorched = true
				fx("spawn_scorch_decal", [get_parent(), Vector3(position.x, g - lift, position.z), _half_len + 1.0])
			if velocity.y < 1.2:
				velocity.y = 0.0
				# rebah ke sisi terdekat lalu diam
				var ease_w := minf(delta * 8.0, 1.0)
				_spin = Vector3.ZERO
				rotation.x = lerp_angle(rotation.x, snappedf(rotation.x, PI), ease_w)
				rotation.z = lerp_angle(rotation.z, snappedf(rotation.z, PI / 2.0), ease_w)
				_resting = Vector2(velocity.x, velocity.z).length() < 0.3 and absf(angle_difference(rotation.z, snappedf(rotation.z, PI / 2.0))) < 0.03 and absf(angle_difference(rotation.x, snappedf(rotation.x, PI))) < 0.03
		if _smoke:
			_aim_particles()
	if _rider and _rider.top_level:
		_rider_vel.y -= GRAVITY * delta
		_rider.global_position += _rider_vel * delta
		_rider.rotate_x(7.0 * delta)
		var rg := ground(height_fn, _rider.global_position.x, _rider.global_position.z) + 0.3
		if _rider.global_position.y < rg:
			_rider.global_position.y = rg
			_rider_vel = Vector3.ZERO
	if _timer < 1.5:
		_fire.emitting = false
	if _timer <= 0.0:
		respawn()
		if respawn_hook.is_valid():
			respawn_hook.call(self)

func _ensure_particles() -> void:
	if _smoke:
		return
	var size := clampf(_half_len / 2.1, 0.6, 1.5)
	_smoke = _particles(Color(0.04, 0.04, 0.04, 0.9), 30, 3.5, 0.5 * size, 3.5, false)
	_smoke.gravity = Vector3(0.25, 0.8, 0)
	_fire = _particles(Color(1.0, 0.65, 0.1, 1.0), 24, 0.8, 0.38 * size, 2.8, true)
	_fire.gravity = Vector3(0, 1.5, 0)

func _particles(color: Color, amount: int, life: float, size: float, rise: float, emissive: bool) -> CPUParticles3D:
	var p: CPUParticles3D = FX_SCRIPT.make_particles(amount, life, size, color, emissive)
	FX_SCRIPT.soften(p, size, emissive)
	p.one_shot = false
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 18.0
	p.initial_velocity_min = rise * 0.5
	p.initial_velocity_max = rise
	p.emission_sphere_radius = 0.6
	p.scale_amount_min = 0.8
	p.scale_amount_max = 1.9
	p.visibility_range_end = SMOKE_VIEW_RANGE
	p.position = Vector3(0, 1.0, 0)
	p.emitting = false
	add_child(p)
	return p
