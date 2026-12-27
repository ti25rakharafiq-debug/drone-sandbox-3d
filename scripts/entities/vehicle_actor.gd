class_name VehicleActor
extends CharacterBody3D
## Mobil/motor yang bisa dihancurkan. File ini juga memuat helper prosedural
## (static) dan kelas Creature yang dipakai manager NPC & satwa.

const LAYER_VEHICLE := 8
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
const STATS := {
	"motorcycle": {"hp": 35.0, "points": 100, "half_len": 1.1, "roof": 1.35},
	"car": {"hp": 70.0, "points": 150, "half_len": 2.1, "roof": 1.35},
	"van": {"hp": 90.0, "points": 170, "half_len": 2.4, "roof": 1.75},
	"truck": {"hp": 130.0, "points": 220, "half_len": 3.3, "roof": 2.3},
	"mil_truck": {"hp": 160.0, "points": 300, "half_len": 3.3, "roof": 2.3},
}

static var _mats: Dictionary = {}
static var _batch_mats: Dictionary = {}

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

static func char_meshes(node: Node, burnt: bool) -> void:
	if node is MeshInstance3D:
		node.material_override = mat(Color(0.07, 0.06, 0.05)) if burnt else null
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

	func commit(mesh: ArrayMesh, material: Material) -> void:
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
	if x >= 300.0 and x <= 660.0 and z >= 160.0 and z <= 520.0:
		return 4.0
	return 0.0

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

var _own_drone_cache: DroneCache
var _node := Vector2i.ZERO
var _dir := Vector2i(1, 0)
var _next_dir := Vector2i(1, 0)
var _target := Vector3.ZERO
var _speed := 0.0
var _cruise := 11.0
var _half_len := 2.1
var _sense_t := 0.0
var _ground_t := 0.0
var _gap := INF
var _stuck := 0.0
var _ignore := 0.0
var _spin := Vector3.ZERO
var _timer := 0.0
var _wheels: Array[Node3D] = []
var _axles: Dictionary = {}
var _visual: Node3D
var _rider: Node3D
var _rider_vel := Vector3.ZERO
var _smoke: CPUParticles3D
var _fire: CPUParticles3D
## Rute jalan penghubung (polyline). Kosong = berkeliling di grid jalan.
var _path: Array[Vector3] = []
var _path_i := 0
var _path_step := 1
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
		"car":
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
	match vehicle_type:
		"motorcycle":
			_build_motorcycle()
			shape(self, Vector3(0.8, 1.8, 2.2), Vector3(0, 0.95, 0))
		"van":
			_build_van()
			shape(self, Vector3(2.2, 2.2, 4.8), Vector3(0, 1.2, 0))
		"truck", "mil_truck":
			_build_truck(vehicle_type == "mil_truck")
			shape(self, Vector3(2.5, 2.8, 6.6), Vector3(0, 1.55, 0))
		_:
			_build_car()
			shape(self, Vector3(2.0, 1.5, 4.2), Vector3(0, 0.85, 0))
	batch_static(_visual, VEHICLE_VIEW_RANGE, LIGHT_VIEW_RANGE)
	for axle in _wheels:
		batch_static(axle, WHEEL_VIEW_RANGE, WHEEL_VIEW_RANGE)
	if _rider:
		batch_static(_rider, RIDER_VIEW_RANGE, RIDER_VIEW_RANGE)
	respawn()

## Roda kiri-kanan satu poros berbagi pivot sehingga jadi satu mesh.
func _wheel(pos: Vector3, radius: float, width: float) -> void:
	var key := Vector2(pos.y, pos.z)
	if not _axles.has(key):
		var axle := pivot(_visual, Vector3(0, pos.y, pos.z))
		_axles[key] = axle
		_wheels.append(axle)
	var w: Node3D = _axles[key]
	var offset := Vector3(pos.x, 0, 0)
	var tire := CylinderMesh.new()
	tire.top_radius = radius
	tire.bottom_radius = radius
	tire.height = width
	tire.radial_segments = 10
	tire.rings = 0
	part(w, tire, offset, Color(0.08, 0.08, 0.08)).rotation.z = PI / 2.0
	# palang pelek supaya putaran roda terlihat
	box(w, Vector3(width + 0.02, radius * 1.5, 0.08), offset, Color(0.7, 0.7, 0.75))

func _build_car() -> void:
	var paint := Color.from_hsv(randf(), 0.8, 0.95)
	var suv := randf() < 0.4
	var cab_h := 0.8 if suv else 0.6
	var cab_len := 2.5 if suv else 1.9
	var cab_z := 0.55 if suv else 0.25
	box(_visual, Vector3(1.9, 0.65, 4.1), Vector3(0, 0.7, 0), paint)
	box(_visual, Vector3(1.7, cab_h, cab_len), Vector3(0, 1.02 + cab_h * 0.5, cab_z), Color(0.35, 0.65, 0.85, 0.65))
	box(_visual, Vector3(1.75, 0.1, cab_len * 0.85), Vector3(0, 1.07 + cab_h, cab_z), paint)
	for sx in [-0.65, 0.65]:
		box(_visual, Vector3(0.4, 0.18, 0.06), Vector3(sx, 0.75, -2.07), Color(1.0, 0.95, 0.7), true)
		box(_visual, Vector3(0.4, 0.18, 0.06), Vector3(sx, 0.75, 2.07), Color(0.9, 0.05, 0.05), true)
	for sx in [-0.95, 0.95]:
		for sz in [-1.35, 1.35]:
			_wheel(Vector3(sx, 0.42, sz), 0.42, 0.3)

func _build_motorcycle() -> void:
	var paint := Color.from_hsv(randf(), 0.85, 0.9)
	var dark := Color(0.12, 0.12, 0.14)
	_wheel(Vector3(0, 0.38, -0.8), 0.38, 0.14)
	_wheel(Vector3(0, 0.38, 0.8), 0.38, 0.16)
	box(_visual, Vector3(0.34, 0.35, 1.2), Vector3(0, 0.62, 0), paint)
	box(_visual, Vector3(0.3, 0.12, 0.7), Vector3(0, 0.85, 0.3), dark) # jok
	box(_visual, Vector3(0.1, 0.75, 0.1), Vector3(0, 0.75, -0.7), dark).rotation.x = 0.35 # garpu
	box(_visual, Vector3(0.8, 0.07, 0.07), Vector3(0, 1.12, -0.55), dark) # stang
	box(_visual, Vector3(0.12, 0.12, 0.8), Vector3(0.24, 0.4, 0.65), Color(0.7, 0.7, 0.72)) # knalpot
	box(_visual, Vector3(0.22, 0.16, 0.08), Vector3(0, 0.9, -0.8), Color(1.0, 0.95, 0.7), true)
	box(_visual, Vector3(0.18, 0.1, 0.06), Vector3(0, 0.75, 1.0), Color(0.9, 0.05, 0.05), true)
	_rider = pivot(_visual, Vector3(0, 0.95, 0.15))
	var shirt := Color.from_hsv(randf(), 0.7, 0.85)
	box(_rider, Vector3(0.45, 0.65, 0.3), Vector3(0, 0.33, 0), shirt).rotation.x = -0.3
	ball(_rider, 0.2, Vector3(0, 0.84, -0.18), paint) # helm
	for sx in [-0.16, 0.16]:
		box(_rider, Vector3(0.14, 0.16, 0.55), Vector3(sx, 0.0, -0.2), dark)
		box(_rider, Vector3(0.13, 0.5, 0.14), Vector3(sx, -0.25, -0.45), dark)
		box(_rider, Vector3(0.1, 0.1, 0.55), Vector3(sx * 1.8, 0.4, -0.35), shirt)

func _lights(half_width: float, half_len: float, y: float) -> void:
	for sx in [-half_width, half_width]:
		box(_visual, Vector3(0.4, 0.2, 0.08), Vector3(sx, y, -half_len), Color(1.0, 0.95, 0.7), true)
		box(_visual, Vector3(0.4, 0.2, 0.08), Vector3(sx, y, half_len), Color(0.9, 0.05, 0.05), true)

func _build_van() -> void:
	var paint := Color.from_hsv(randf(), 0.65, 0.95)
	box(_visual, Vector3(2.1, 1.55, 4.7), Vector3(0, 1.25, 0), paint)
	box(_visual, Vector3(1.9, 0.6, 0.08), Vector3(0, 1.6, -2.36), Color(0.3, 0.55, 0.75))
	box(_visual, Vector3(0.9, 0.06, 3.6), Vector3(0, 2.06, 0.2), Color(0.97, 0.97, 0.97))
	_lights(0.7, 2.37, 0.85)
	for sx in [-1.05, 1.05]:
		for sz in [-1.55, 1.55]:
			_wheel(Vector3(sx, 0.44, sz), 0.44, 0.3)

func _build_truck(military: bool) -> void:
	var paint := Color(0.27, 0.32, 0.16) if military else Color.from_hsv(randf(), 0.8, 0.85)
	var cargo := Color(0.42, 0.4, 0.25) if military else Color(0.92, 0.92, 0.88)
	box(_visual, Vector3(2.0, 0.3, 6.4), Vector3(0, 0.75, 0), Color(0.1, 0.1, 0.1))
	box(_visual, Vector3(2.3, 1.7, 1.8), Vector3(0, 1.75, -2.35), paint)
	box(_visual, Vector3(2.1, 0.65, 0.08), Vector3(0, 2.1, -3.27), Color(0.25, 0.45, 0.6))
	box(_visual, Vector3(2.4, 1.85, 4.0), Vector3(0, 1.85, 0.7), cargo)
	# penanda atap agar mudah dikenali dari udara
	var mark := Color(0.9, 0.9, 0.8) if military else paint
	box(_visual, Vector3(1.0, 0.05, 1.0), Vector3(0, 2.8, 0.7), mark)
	_lights(0.8, 3.28, 1.1)
	for sx in [-1.1, 1.1]:
		for sz in [-2.4, 0.9, 2.3]:
			_wheel(Vector3(sx, 0.5, sz), 0.5, 0.36)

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

func respawn() -> void:
	is_destroyed = false
	hp = max_hp
	_timer = 0.0
	_speed = 0.0
	_stuck = 0.0
	_ignore = 0.0
	_gap = INF
	_sense_t = randf() * SENSE_INTERVAL
	_ground_t = randf() * FAR_INTERVAL
	velocity = Vector3.ZERO
	rotation = Vector3.ZERO
	collision_layer = LAYER_VEHICLE
	_resting = false
	_scorched = false
	char_meshes(_visual, false)
	if _smoke:
		_smoke.emitting = false
		_fire.emitting = false
		_aim_particles()
	if _rider:
		_rider.top_level = false
		_rider.transform = Transform3D(Basis(), Vector3(0, 0.95, 0.15))
	if _path.size() >= 2:
		_respawn_on_path()
		return
	for _attempt in 12:
		var start := Vector2i(randi() % roads_x.size(), randi() % roads_z.size())
		var dirs: Array[Vector2i] = []
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if _valid(start + d):
				dirs.append(d)
		_dir = dirs[randi() % dirs.size()]
		_node = start + _dir
		_next_dir = _choose_dir(_node, _dir)
		_target = _corner(_node, _dir, _next_dir)
		var from := Vector3(float(roads_x[start.x]), 0, float(roads_z[start.y])) + _lane_offset(_dir)
		position = from.lerp(_target, randf_range(0.1, 0.8))
		position.y = ground(height_fn, position.x, position.z)
		if _is_clear(8.0):
			break
	rotation.y = atan2(-float(_dir.x), -float(_dir.y))

## Pasang rute jalan penghubung/pinggiran; kendaraan bolak-balik di lajur kanan.
func set_route(points: Array) -> void:
	_path.clear()
	for p in points:
		_path.append(p)
	if _path.size() >= 2:
		respawn()

func _path_target() -> Vector3:
	var here: Vector3 = _path[_path_i]
	var dir := here - _path[_path_i - _path_step]
	dir.y = 0.0
	dir = dir.normalized()
	return here + Vector3(-dir.z, 0, dir.x) * LANE

func _respawn_on_path() -> void:
	for _attempt in 12:
		_path_step = 1 if randf() < 0.5 else -1
		var seg := randi() % (_path.size() - 1)
		_path_i = seg + 1 if _path_step > 0 else seg
		var from: Vector3 = _path[_path_i - _path_step]
		_target = _path_target()
		var dir := _path[_path_i] - from
		dir.y = 0.0
		dir = dir.normalized()
		position = (from + Vector3(-dir.z, 0, dir.x) * LANE).lerp(_target, randf_range(0.05, 0.9))
		position.y = ground(height_fn, position.x, position.z)
		rotation.y = atan2(-dir.x, -dir.z)
		if _is_clear(8.0):
			break

func _advance_path() -> void:
	if _path_i + _path_step < 0 or _path_i + _path_step >= _path.size():
		_path_step = -_path_step
	_path_i += _path_step
	_target = _path_target()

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
		if rel.length_squared() > 400.0:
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

func _physics_process(delta: float) -> void:
	if is_destroyed:
		_tumble(delta)
		return
	var to := _target - position
	to.y = 0.0
	var reached := to.length() < maxf(1.0, _speed * delta * 1.5)
	if reached and _path.size() >= 2:
		_advance_path()
		to = _target - position
		to.y = 0.0
	elif reached:
		_node += _next_dir
		_dir = _next_dir
		if not _valid(_node):
			respawn()
			return
		_next_dir = _choose_dir(_node, _dir)
		_target = _corner(_node, _dir, _next_dir)
		to = _target - position
		to.y = 0.0
	var fwd := to.normalized()
	var want := _cruise
	var far := _is_far()
	_ignore = maxf(_ignore - delta, 0.0)
	_sense_t -= delta
	if _sense_t <= 0.0:
		_sense_t = FAR_INTERVAL if far else SENSE_INTERVAL
		_gap = _blocked_ahead(fwd)
	elif _gap < INF:
		_gap -= _speed * delta
	if _ignore <= 0.0 and _gap < INF:
		want = _cruise * clampf((_gap - 0.8) / 7.0, 0.0, 1.0)
	# cegah deadlock di persimpangan
	_stuck = _stuck + delta if want < 0.5 else 0.0
	if _stuck > 3.0:
		_ignore = 1.5
		_stuck = 0.0
	_speed = move_toward(_speed, want, (20.0 if want < _speed else 6.0) * delta)
	position += fwd * _speed * delta
	_ground_t -= delta
	if not far or _ground_t <= 0.0:
		_ground_t = FAR_INTERVAL
		position.y = ground(height_fn, position.x, position.z)
	rotation.y = lerp_angle(rotation.y, atan2(-fwd.x, -fwd.z), minf(delta * 9.0, 1.0))
	if not far:
		for w in _wheels:
			w.rotate_x(-_speed * delta / 0.4)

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
	var explosive := "payload" in kind or "explo" in kind or "bomb" in kind
	hp -= maxf(damage, 0.0) * multiplier
	if hp > 0.0:
		if hp < max_hp * 0.5:
			_ensure_particles()
			_smoke.emitting = true
		_speed *= 0.4
		return result(true, false, "vehicle", 0, zone)
	var points: int = STATS[vehicle_type]["points"]
	_destroy(impulse, explosive)
	if explosive or impulse.length() > 9.0:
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
	if not fx("spawn_target_blast", [host, at, "medium", size]):
		fx("spawn", [host, at, 3.0 * size, false])

## Arah asap & api tetap ke atas walau bodi terbalik.
func _aim_particles() -> void:
	var inv := basis.orthonormalized().inverse()
	for p: CPUParticles3D in [_smoke, _fire]:
		p.direction = inv * Vector3.UP
		p.position = inv * Vector3(0, 1.0, 0)

func _destroy(impulse: Vector3, explosive: bool) -> void:
	is_destroyed = true
	hp = 0.0
	_timer = randf_range(13.0, 15.0)
	_resting = false
	_scorched = false
	var boost := 1.5 if explosive else 1.0
	velocity = (impulse * boost).limit_length(20.0) + Vector3(0, 7.0 * boost, 0)
	_spin = Vector3(randf_range(-6, 6), randf_range(-5, 5), randf_range(-6, 6)) * boost
	set_deferred("collision_layer", 0)
	char_meshes(_visual, true)
	_ensure_particles()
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
	if _timer < 6.0:
		_fire.emitting = false
	if _timer <= 0.0:
		respawn()

func _ensure_particles() -> void:
	if _smoke:
		return
	_smoke = _particles(Color(0.05, 0.05, 0.05, 0.7), 14, 1.8, 0.9, 2.5)
	_fire = _particles(Color(1.0, 0.45, 0.05, 0.9), 10, 0.6, 0.55, 1.8)

func _particles(color: Color, amount: int, life: float, size: float, rise: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	quad.material = m
	p.mesh = quad
	p.amount = amount
	p.lifetime = life
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 20.0
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = rise * 0.6
	p.initial_velocity_max = rise
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.5
	p.position = Vector3(0, 1.0, 0)
	p.emitting = false
	add_child(p)
	return p
