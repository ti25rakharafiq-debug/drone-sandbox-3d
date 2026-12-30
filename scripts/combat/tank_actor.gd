class_name TankActor
extends CharacterBody3D
## Tank patroli dengan zona armor dan cook-off.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const Mil = preload("res://scripts/visuals/v6_08_military.gd")
const MAX_HP := 140.0
const DETECT_RANGE := 120.0
const MOVE_SPEED := 3.2
const RESPAWN_TIME := 25.0
const POINTS := 500
const VIS_RANGE := 190.0
const VIS_MARGIN := 10.0
const BEEP_GAP_MS := 2500
const DUST_RANGE := 130.0
const FAR_RANGE := 260.0
const RAM_MIN_DAMAGE := 12.0
const RAM_MIN_IMPULSE := 3.0
const FIRE_VIEW_RANGE := 200.0

static var _mesh_cache: Dictionary = {}
static var _vcol_mat: StandardMaterial3D
static var _burnt_mat: StandardMaterial3D
static var _tracer_mesh: BoxMesh
static var _last_beep_ms: int = -BEEP_GAP_MS
const ARMOR := {"front": 0.45, "side": 0.95, "top": 2.2, "rear": 2.2}

var hp: float = MAX_HP
var destroyed: bool = false

var _points: Array[Vector3] = []
var _height_fn: Callable = Callable()
var _wp: int = 0
var _visual: Node3D
var _turret: Node3D
var _gun: Node3D
var _warn_mat: StandardMaterial3D
var _turret_shape: CollisionShape3D
var _lock_time: float = 0.0
var _tracer_cd: float = 0.0
var _locked: bool = false
var _scan_t: float = 0.0
var _drone: Node3D
var _drone_cd: float = 0.0
var _wreck: TurretToss
var _dust: CPUParticles3D
var _beacon: MeshInstance3D
var _beacon_t: float = 0.0
var _far_accum: float = 0.0


## Turret terlempar: balistik + pantulan manual, pasti mendarat miring di tanah
## walau medan tidak punya collider.
class TurretToss extends Node3D:
	const GRAVITY := 16.0
	const REST_LIFT := 0.45
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	var height_fn := Callable()
	var rest_tilt := Vector3.ZERO
	var landed := false
	var _bounces := 0

	func _physics_process(delta: float) -> void:
		if landed:
			rotation.x = lerp_angle(rotation.x, rest_tilt.x, minf(delta * 8.0, 1.0))
			rotation.z = lerp_angle(rotation.z, rest_tilt.z, minf(delta * 8.0, 1.0))
			if absf(angle_difference(rotation.x, rest_tilt.x)) + absf(angle_difference(rotation.z, rest_tilt.z)) < 0.01:
				set_physics_process(false)
			return
		velocity.y -= GRAVITY * delta
		position += velocity * delta
		rotation += spin * delta
		var floor_y := Kit.ground(height_fn, position.x, position.z) + REST_LIFT
		if position.y > floor_y or velocity.y > 0.0:
			return
		position.y = floor_y
		_bounces += 1
		ExplosionFx.spawn_smoke_puff(get_parent(), global_position, Color(0.3, 0.26, 0.2, 0.7))
		if _bounces >= 3 or absf(velocity.y) < 3.0:
			landed = true
			rest_tilt = Vector3(randf_range(0.25, 0.5) * signf(randf() - 0.5), 0.0, randf_range(0.3, 0.6) * signf(randf() - 0.5))
			return
		velocity = Vector3(velocity.x * 0.55, -velocity.y * 0.35, velocity.z * 0.55)
		spin *= 0.45


func _init() -> void:
	collision_layer = 16
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("tanks")


func _ready() -> void:
	_scan_t = randf() * TAU
	_drone_cd = randf() * 0.5
	_add_shape(Vector3(3.4, 1.2, 6.0), Vector3(0, 1.0, 0))
	_turret_shape = _add_shape(Vector3(2.4, 0.8, 2.8), Vector3(0, 2.0, 0.2))
	_build_visual()
	# Di luar _visual agar tidak ikut digosongkan saat cook-off
	add_child(Mil.ao_quad(5.2, 8.0))


func setup(patrol_points: Array, height_fn: Callable = Callable()) -> void:
	_height_fn = height_fn
	_points.clear()
	for p in patrol_points:
		if p is Vector3:
			_points.append(p)
	_reset_position()


## Rute patroli yang menutup seluruh rect militer (4 sektor + 1 ring luar),
## tetap di dalam fraksi 0.2..0.8 agar tidak menabrak menara/bunker di tepi.
static func military_patrol_loops(rect: Rect2) -> Array:
	var loops: Array = []
	for cell: Rect2 in [Rect2(0.2, 0.2, 0.26, 0.26), Rect2(0.54, 0.2, 0.26, 0.26),
			Rect2(0.2, 0.56, 0.26, 0.24), Rect2(0.54, 0.56, 0.26, 0.24), Rect2(0.21, 0.21, 0.58, 0.58)]:
		var a := rect.position + rect.size * cell.position
		var b := rect.position + rect.size * cell.end
		loops.append([Vector3(a.x, 0, a.y), Vector3(b.x, 0, a.y), Vector3(b.x, 0, b.y), Vector3(a.x, 0, b.y)])
	return loops


func get_blast_distance(pos: Vector3) -> float:
	return maxf(0.0, pos.distance_to(global_position + Vector3.UP * 1.4) - 2.0)


func _reset_position() -> void:
	if _points.is_empty():
		return
	_wp = 1 % _points.size()
	global_position = _grounded(_points[0])


func _grounded(p: Vector3) -> Vector3:
	return Vector3(p.x, Kit.ground(_height_fn, p.x, p.z), p.z)


func _add_shape(sz: Vector3, at: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	cs.shape = box
	cs.position = at
	add_child(cs)
	return cs


func _box(parent: Node3D, sz: Vector3, at: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = at
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = VIS_RANGE
	mi.visibility_range_end_margin = VIS_MARGIN
	parent.add_child(mi)
	return mi


# Daftar part: [mesh, transform, warna]; digabung menjadi satu ArrayMesh
func _pb(list: Array, sz: Vector3, at: Vector3, color: Color, rot: Vector3 = Vector3.ZERO) -> void:
	var bm := BoxMesh.new()
	bm.size = sz
	list.append([bm, Transform3D(Basis.from_euler(rot), at), color])


func _pc(list: Array, radius: float, length: float, at: Vector3, color: Color, rot: Vector3 = Vector3.ZERO) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = length
	cm.radial_segments = 10
	cm.rings = 0
	list.append([cm, Transform3D(Basis.from_euler(rot), at), color])


func _merge(list: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base := 0
	for part in list:
		var arrays: Array = (part[0] as PrimitiveMesh).get_mesh_arrays()
		var xf: Transform3D = part[1]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in verts.size():
			st.set_color(part[2])
			st.set_normal(xf.basis * normals[i])
			st.add_vertex(xf * verts[i])
		for idx in indices:
			st.add_index(base + idx)
		base += verts.size()
	return st.commit()


func _build_mesh_cache() -> void:
	if not _mesh_cache.is_empty():
		return
	_vcol_mat = StandardMaterial3D.new()
	_vcol_mat.vertex_color_use_as_albedo = true
	_vcol_mat.vertex_color_is_srgb = true
	_vcol_mat.roughness = 0.72
	_vcol_mat.metallic = 0.15
	_vcol_mat.albedo_texture = Mil.camo_texture()
	_vcol_mat.uv1_triplanar = true
	_vcol_mat.uv1_scale = Vector3.ONE * 0.4

	var olive := Color(0.29, 0.33, 0.17)
	var dark := Color(0.09, 0.09, 0.08)
	var era := Color(0.36, 0.39, 0.22)

	var hull: Array = []
	var hull_detail: Array = []
	_pb(hull, Vector3(2.5, 0.8, 5.4), Vector3(0, 1.0, 0), olive)
	_pb(hull, Vector3(2.5, 0.15, 1.5), Vector3(0, 1.15, -2.9), olive, Vector3(0.55, 0, 0))
	_pb(hull, Vector3(2.3, 0.18, 1.5), Vector3(0, 1.5, 1.9), dark)
	for i in 5:
		_pb(hull_detail, Vector3(1.8, 0.04, 0.1), Vector3(0, 1.62, 1.35 + i * 0.27), olive)
	for side in [-1.0, 1.0]:
		_pb(hull, Vector3(0.65, 0.75, 6.0), Vector3(side * 1.45, 0.55, 0), dark)
		_pb(hull, Vector3(0.75, 0.12, 6.1), Vector3(side * 1.45, 1.0, 0), olive)
		for i in 6:
			_pc(hull, 0.36, 0.72, Vector3(side * 1.45, 0.42, -2.4 + i * 0.96), olive, Vector3(0, 0, PI / 2))
		for i in 6:
			_pb(hull_detail, Vector3(0.14, 0.38, 0.65), Vector3(side * 1.86, 0.92, -2.1 + i * 0.82), era)
	# Mata rantai dan hub roda
	var link := Color(0.17, 0.16, 0.14)
	for side in [-1.0, 1.0]:
		for i in 22:
			_pb(hull_detail, Vector3(0.72, 0.08, 0.17), Vector3(side * 1.45, 0.17, -2.83 + i * 0.27), link)
		for i in 4:
			for end_z in [-3.02, 3.02]:
				_pb(hull_detail, Vector3(0.7, 0.09, 0.07), Vector3(side * 1.45, 0.28 + i * 0.18, end_z), link)
		for i in 6:
			_pc(hull_detail, 0.13, 0.82, Vector3(side * 1.45, 0.42, -2.4 + i * 0.96), dark, Vector3(0, 0, PI / 2))
	for i in 4:
		_pb(hull_detail, Vector3(0.52, 0.16, 0.45), Vector3(-0.9 + i * 0.6, 1.42, -2.35), era, Vector3(0.3, 0, 0))

	var turret: Array = []
	var turret_detail: Array = []
	_pb(turret, Vector3(2.1, 0.7, 2.5), Vector3(0, 0.4, 0), olive)
	_pb(turret, Vector3(1.5, 0.55, 0.8), Vector3(0, 0.35, 1.55), olive)
	_pc(turret, 0.38, 0.22, Vector3(0.5, 0.85, 0.3), dark)
	for side in [-1.0, 1.0]:
		_pb(turret_detail, Vector3(0.6, 0.45, 0.35), Vector3(side * 0.72, 0.4, -1.35), era, Vector3(0, -side * 0.45, 0))
		for i in 3:
			_pb(turret_detail, Vector3(0.18, 0.4, 0.55), Vector3(side * 1.14, 0.4, -0.7 + i * 0.65), era)
	_pc(turret_detail, 0.025, 2.2, Vector3(-0.8, 1.85, 1.1), dark)
	_pc(turret_detail, 0.018, 1.5, Vector3(0.85, 1.5, 1.15), dark, Vector3(0, 0, -0.12))
	# Wajah turret berbaji, keranjang belakang, dan senapan atap
	for side in [-1.0, 1.0]:
		_pb(turret_detail, Vector3(0.85, 0.12, 0.6), Vector3(side * 0.6, 0.8, -1.05), era, Vector3(0.28, -side * 0.45, 0))
	_pb(turret_detail, Vector3(1.9, 0.06, 0.06), Vector3(0, 0.62, 1.95), dark)
	_pb(turret_detail, Vector3(0.07, 0.09, 0.9), Vector3(0.5, 1.08, 0.0), dark)

	var gun: Array = []
	_pb(gun, Vector3(0.6, 0.45, 0.45), Vector3.ZERO, olive)
	_pc(gun, 0.12, 3.8, Vector3(0, 0, -2.0), olive, Vector3(PI / 2, 0, 0))
	_pc(gun, 0.18, 0.3, Vector3(0, 0, -3.95), dark, Vector3(PI / 2, 0, 0))
	_pb(gun, Vector3(0.42, 0.2, 0.16), Vector3(0, 0, -4.14), dark)
	_pc(gun, 0.17, 0.6, Vector3(0, 0, -2.3), olive, Vector3(PI / 2, 0, 0))

	_mesh_cache = {
		"hull": _merge(hull), "hull_detail": _merge(hull_detail),
		"turret": _merge(turret), "turret_detail": _merge(turret_detail),
		"gun": _merge(gun),
	}


func _part(parent: Node3D, key: String, shadow: bool) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh_cache[key]
	mi.material_override = _vcol_mat
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = VIS_RANGE
	mi.visibility_range_end_margin = VIS_MARGIN
	parent.add_child(mi)


func _build_visual() -> void:
	_build_mesh_cache()
	_visual = Node3D.new()
	add_child(_visual)
	_part(_visual, "hull", false)
	_part(_visual, "hull_detail", false)

	_turret = Node3D.new()
	_turret.position = Vector3(0, 1.6, 0.2)
	_visual.add_child(_turret)
	_part(_turret, "turret", false)
	_part(_turret, "turret_detail", false)

	_gun = Node3D.new()
	_gun.position = Vector3(0, 0.4, -1.25)
	_turret.add_child(_gun)
	_part(_gun, "gun", false)

	# Lampu peringatan berkedip, jadi materialnya lokal per tank
	if _warn_mat == null:
		_warn_mat = FX.make_mat(Color(0.25, 0.02, 0.02)).duplicate() as StandardMaterial3D
		_warn_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_box(_turret, Vector3(0.16, 0.16, 0.16), Vector3(-0.5, 0.85, -0.5), _warn_mat)

	# Lampu patroli kecil: emisif tanpa cahaya dinamis
	_beacon = _box(_turret, Vector3(0.12, 0.1, 0.12), Vector3(0.75, 0.82, 0.75), FX.make_mat(Color(1.0, 0.65, 0.05), true))

	_dust = FX.make_particles(10, 1.3, 0.35, Color(0.62, 0.53, 0.38, 0.45), false)
	FX.soften(_dust, 0.45, false)
	_dust.position = Vector3(0, 0.3, 3.1)
	_dust.direction = Vector3(0, 0.4, 1)
	_dust.spread = 35.0
	_dust.initial_velocity_min = 0.4
	_dust.initial_velocity_max = 1.2
	_dust.gravity = Vector3(0, 0.3, 0)
	_dust.emission_sphere_radius = 1.2
	_dust.visibility_range_end = DUST_RANGE
	_dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual.add_child(_dust)


var _v39_cam: Camera3D
var _rig: Node

func _v39_camera() -> Camera3D:
	if not is_instance_valid(_v39_cam) or not _v39_cam.current:
		_v39_cam = get_viewport().get_camera_3d()
	return _v39_cam

var _sleep: bool = false
var _sleep_check: float = 0.0
var _cam_d2: float = 0.0
static var _perf_frame: int = -1
static var _perf_us: int = 0

func _update_sleep() -> void:
	var cam: Camera3D = _v39_camera()
	var sleeping: bool = false
	_cam_d2 = 0.0
	if cam != null:
		var eye: Vector3 = cam.global_position
		var fwd: Vector3 = -cam.global_transform.basis.z
		if not is_instance_valid(_rig):
			_rig = get_tree().get_first_node_in_group("camera_rig")
		if is_instance_valid(_rig) and _rig.has_method("get_cam_pos") and _rig.has_method("get_cam_forward"):
			eye = _rig.call("get_cam_pos")
			fwd = _rig.call("get_cam_forward")
		var off: Vector3 = global_position - eye
		_cam_d2 = off.length_squared()
		sleeping = _cam_d2 > 185.0 * 185.0 or (_cam_d2 > 120.0 * 120.0 and off.normalized().dot(fwd) < 0.35)
	_sleep_check = 0.5 if _cam_d2 > 185.0 * 185.0 else 0.2
	if sleeping == _sleep:
		return
	_sleep = sleeping
	visible = not sleeping
	if sleeping:
		_far_accum = 0.0
		_lock_time = 0.0
		_locked = false
		_dust.emitting = false

func _physics_process(delta: float) -> void:
	var t0: int = Time.get_ticks_usec()
	_tick(delta)
	var frame: int = Engine.get_physics_frames()
	if frame != _perf_frame:
		_perf_frame = frame
		_perf_us = 0
	_perf_us += Time.get_ticks_usec() - t0
	var perf: Dictionary = Engine.get_meta("perf_ms", {})
	perf["tank"] = float(_perf_us) / 1000.0
	Engine.set_meta("perf_ms", perf)

func _tick(delta: float) -> void:
	_sleep_check -= delta
	if _sleep_check <= 0.0:
		_update_sleep()
	if _sleep or destroyed:
		return
	var cam_d2: float = _cam_d2
	_far_accum += delta
	if cam_d2 > 160.0 * 160.0 and _far_accum < 0.3:
		return
	var step := minf(_far_accum, 0.4)
	_far_accum = 0.0
	var before := global_position
	_patrol(step)
	var moving := before.distance_squared_to(global_position) > 0.0001 and cam_d2 < DUST_RANGE * DUST_RANGE
	if _dust.emitting != moving:
		_dust.emitting = moving
	_beacon_t += step
	_beacon.visible = fmod(_beacon_t, 1.2) < 0.6
	_track_drone(step)


func _patrol(delta: float) -> void:
	if _points.size() < 2:
		return
	var to := _points[_wp] - global_position
	to.y = 0.0
	if to.length() < 1.5:
		_wp = (_wp + 1) % _points.size()
		return
	var want := atan2(-to.x, -to.z)
	var diff := wrapf(want - rotation.y, -PI, PI)
	rotation.y += clampf(diff, -0.8 * delta, 0.8 * delta)
	var speed := MOVE_SPEED * clampf(1.0 - absf(diff), 0.0, 1.0)
	var next := global_position - global_transform.basis.z * speed * delta
	global_position = _grounded(next)


func _find_drone() -> Node3D:
	var n := get_tree().get_first_node_in_group("drone")
	if n == null:
		n = get_tree().get_first_node_in_group("player_drone")
	if n == null:
		n = get_tree().get_first_node_in_group("player")
	return n as Node3D


func _cached_drone(delta: float) -> Node3D:
	_drone_cd -= delta
	if _drone_cd <= 0.0:
		_drone_cd = 0.5
		_drone = _find_drone()
	if is_instance_valid(_drone):
		return _drone
	return null


func _track_drone(delta: float) -> void:
	_scan_t += delta
	var drone := _cached_drone(delta)
	var want := sin(_scan_t * 0.35) * 1.4
	var pitch := 0.0
	var in_range := false
	if drone != null and drone.global_position.distance_to(global_position) < DETECT_RANGE:
		in_range = true
		var d := drone.global_position - _gun.global_position
		want = wrapf(atan2(-d.x, -d.z) - rotation.y, -PI, PI)
		pitch = clampf(atan2(d.y, Vector2(d.x, d.z).length()), -0.08, 1.0)
	var diff := wrapf(want - _turret.rotation.y, -PI, PI)
	_turret.rotation.y += clampf(diff, -1.1 * delta, 1.1 * delta)
	_gun.rotation.x = move_toward(_gun.rotation.x, pitch, 0.8 * delta)
	_turret_shape.rotation.y = _turret.rotation.y

	if in_range and absf(diff) < 0.12:
		_lock_time += delta
	else:
		_lock_time = maxf(0.0, _lock_time - delta * 2.0)
	var now_locked := in_range and _lock_time > 1.2
	# Jeda global: banyak tank / lock putus-sambung tidak membanjiri beep
	if now_locked and not _locked and Time.get_ticks_msec() - _last_beep_ms >= BEEP_GAP_MS:
		_last_beep_ms = Time.get_ticks_msec()
		get_tree().call_group("procedural_audio", "play_beep", "warning")
	_locked = now_locked
	var blink := _locked and fmod(_scan_t, 0.4) < 0.2
	_warn_mat.albedo_color = Color(1, 0.05, 0.02) if blink else Color(0.25, 0.02, 0.02)
	_tracer_cd -= delta
	if _locked and _tracer_cd <= 0.0:
		_tracer_cd = 1.6
		_fire_tracer(drone.global_position)


func _fire_tracer(target: Vector3) -> void:
	# Hanya peringatan visual, sengaja meleset
	var start := _gun.to_global(Vector3(0, 0, -4.2))
	var aim := target + Vector3(randf_range(-2.5, 2.5), randf_range(1.0, 2.5), randf_range(-2.5, 2.5))
	var mat: StandardMaterial3D = FX.make_mat(Color(1.0, 0.75, 0.2), true)
	if _tracer_mesh == null:
		_tracer_mesh = BoxMesh.new()
		_tracer_mesh.size = Vector3(0.07, 0.07, 1.6)
	var tracer := MeshInstance3D.new()
	tracer.mesh = _tracer_mesh
	tracer.material_override = mat
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tracer.visibility_range_end = VIS_RANGE
	add_child(tracer)
	tracer.top_level = true
	tracer.global_position = start
	if start.distance_to(aim) > 0.5 and absf((aim - start).normalized().y) < 0.99:
		tracer.look_at(aim, Vector3.UP)
	var tw := tracer.create_tween()
	tw.tween_property(tracer, "global_position", aim, start.distance_to(aim) / 180.0)
	tw.tween_callback(tracer.queue_free)


func _armor_zone(hit_pos: Vector3) -> String:
	var p := to_local(hit_pos)
	var n: Vector3
	if p.y > 1.6:
		var t := (p - _turret.position).rotated(Vector3.UP, -_turret.rotation.y)
		n = (t - Vector3(0, 0.4, 0)) / Vector3(1.2, 0.4, 1.4)
		# Depan/belakang/samping mengikuti arah turret
	else:
		n = (p - Vector3(0, 1.0, 0)) / Vector3(1.7, 0.6, 3.0)
	if n.y > 0.0 and n.y >= absf(n.x) and n.y >= absf(n.z):
		return "top"
	if absf(n.z) >= absf(n.x):
		return "front" if n.z < 0.0 else "rear"
	return "side"


func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
	if destroyed:
		return {"hit": false, "destroyed": false, "entity_type": "tank", "points": 0, "armor_zone": "none"}
	var zone := _armor_zone(hit_pos)
	var dealt := damage
	var ram: bool = "kinetic" in source_type.to_lower() and (damage >= RAM_MIN_DAMAGE or impulse.length() >= RAM_MIN_IMPULSE)
	if ram:
		# Kamikaze menembus armor zona mana pun (termasuk depan 0.45)
		var mult: float = ARMOR[zone]
		dealt = maxf(damage, MAX_HP / mult + 1.0)
	var killed := _take_damage(dealt, zone, impulse)
	return {"hit": true, "destroyed": killed, "entity_type": "tank", "points": POINTS if killed else 0, "armor_zone": zone}


## Mengembalikan 1 bila tank terkena ledakan, 0 bila diabaikan.
func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
	if destroyed or damage <= 0.0 or not is_inside_tree():
		return 0
	var away := global_position + Vector3.UP - blast_origin
	var impulse := away.normalized() * clampf(force * 0.25, 0.0, 6.0)
	_take_damage(damage, _armor_zone(blast_origin), impulse)
	return 1


func _take_damage(damage: float, zone: String, impulse: Vector3) -> bool:
	var mult: float = ARMOR[zone]
	hp -= maxf(0.0, damage) * mult
	get_tree().call_group("procedural_audio", "play_impact", clampf(damage * mult / 100.0, 0.2, 1.0))
	if hp > 0.0:
		return false
	destroyed = true
	hp = 0.0
	call_deferred("_cook_off", impulse)
	var bus := get_node_or_null("/root/EventBus")
	if bus != null and bus.has_signal("entity_destroyed"):
		bus.emit_signal("entity_destroyed", "tank", global_position, POINTS)
	return true


func _cook_off(impulse: Vector3) -> void:
	_beacon.visible = false
	_dust.emitting = false
	_locked = false
	if _burnt_mat == null:
		_burnt_mat = StandardMaterial3D.new()
		_burnt_mat.albedo_color = Color(0.035, 0.03, 0.028)
		_burnt_mat.roughness = 0.96
	for mi in _visual.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = _burnt_mat
	var ground_pos := _grounded(global_position)
	FX.spawn_target_blast(get_parent(), global_position + Vector3.UP * 1.8, "tank", 1.25)
	FX.play_sound(get_tree(), "large", 1.6)
	FX.spawn_scorch_decal(get_parent(), ground_pos, 5.0)
	FX.spawn_smoke_column(get_parent(), global_position + Vector3.UP * 2.0, RESPAWN_TIME, 1.8)
	_throw_turret(impulse)
	_throw_shards()
	_start_fire()
	get_tree().create_timer(0.35).timeout.connect(_second_flash)
	get_tree().create_timer(RESPAWN_TIME).timeout.connect(_respawn)


## Kilat kedua: amunisi di dalam hull meledak susulan.
func _second_flash() -> void:
	if not destroyed or not is_inside_tree():
		return
	FX.spawn_target_blast(get_parent(), global_position + Vector3.UP * 2.4, "vehicle", 1.1)
	FX.play_sound(get_tree(), "medium", 1.0)


func _throw_turret(impulse: Vector3) -> void:
	var xf := _turret.global_transform.orthonormalized()
	_turret_shape.set_deferred("disabled", true)
	_visual.remove_child(_turret)
	_turret.transform = Transform3D.IDENTITY
	_wreck = TurretToss.new()
	_wreck.top_level = true
	_wreck.transform = xf
	_wreck.height_fn = _height_fn
	var side := Vector3.RIGHT.rotated(Vector3.UP, randf() * TAU) * randf_range(3.0, 5.0)
	_wreck.velocity = side + Vector3.UP * randf_range(12.0, 15.0) + impulse.limit_length(4.0)
	_wreck.spin = Vector3(randf_range(-6, 6), randf_range(-4, 4), randf_range(-6, 6))
	_wreck.add_child(_turret)
	get_parent().add_child(_wreck)


func _throw_shards() -> void:
	for i in 10:
		var dir := Vector3(randf_range(-1, 1), randf_range(0.6, 1.6), randf_range(-1, 1)).normalized()
		var sz := Vector3(randf_range(0.15, 0.6), randf_range(0.05, 0.12), randf_range(0.1, 0.4))
		var color := Color(0.06, 0.055, 0.05).lerp(Color(0.29, 0.33, 0.17), randf() * 0.6)
		FX.spawn_debris(get_parent(), global_position + Vector3.UP * 2.0 + dir, sz, color, dir * randf_range(7.0, 14.0), randf_range(5.0, 8.0))


func _start_fire() -> void:
	var fire: CPUParticles3D = FX.make_particles(40, 1.0, 0.45, Color(1.0, 0.55, 0.08), true)
	fire.direction = Vector3.UP
	fire.spread = 20.0
	fire.initial_velocity_min = 1.0
	fire.initial_velocity_max = 3.0
	fire.gravity = Vector3(0, 1.5, 0)
	fire.emission_sphere_radius = 0.9
	FX.soften(fire, 0.55, true)
	fire.visibility_range_end = FIRE_VIEW_RANGE
	fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fire.position.y = 1.6
	_visual.add_child(fire)
	fire.emitting = true
	var smoke: CPUParticles3D = FX.make_particles(44, 4.5, 0.7, Color(0.04, 0.04, 0.04, 0.9), false)
	smoke.direction = Vector3.UP
	smoke.spread = 14.0
	smoke.initial_velocity_min = 1.5
	smoke.initial_velocity_max = 3.0
	smoke.gravity = Vector3(0.3, 0.7, 0)
	smoke.position.y = 2.4
	FX.soften(smoke, 0.9, false)
	smoke.visibility_range_end = FIRE_VIEW_RANGE
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual.add_child(smoke)
	smoke.emitting = true


func _respawn() -> void:
	_free_wreck()
	_visual.queue_free()
	_turret_shape.disabled = false
	_turret_shape.rotation = Vector3.ZERO
	_build_visual()
	hp = MAX_HP
	_lock_time = 0.0
	destroyed = false
	_reset_position()


func _free_wreck() -> void:
	if is_instance_valid(_wreck):
		_wreck.queue_free()
	_wreck = null


func _exit_tree() -> void:
	_free_wreck()
