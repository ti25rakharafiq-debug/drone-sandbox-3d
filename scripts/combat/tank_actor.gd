class_name TankActor
extends CharacterBody3D
## Tank patroli dengan zona armor dan cook-off.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const MAX_HP := 140.0
const DETECT_RANGE := 120.0
const MOVE_SPEED := 3.2
const RESPAWN_TIME := 25.0
const POINTS := 500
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
var _warn_light: OmniLight3D
var _turret_shape: CollisionShape3D
var _lock_time: float = 0.0
var _tracer_cd: float = 0.0
var _locked: bool = false
var _scan_t: float = 0.0


func _init() -> void:
	collision_layer = 16
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("tanks")


func _ready() -> void:
	_scan_t = randf() * TAU
	_add_shape(Vector3(3.4, 1.2, 6.0), Vector3(0, 1.0, 0))
	_turret_shape = _add_shape(Vector3(2.4, 0.8, 2.8), Vector3(0, 2.0, 0.2))
	_build_visual()


func setup(patrol_points: Array, height_fn: Callable = Callable()) -> void:
	_height_fn = height_fn
	_points.clear()
	for p in patrol_points:
		if p is Vector3:
			_points.append(p)
	_reset_position()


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
	parent.add_child(mi)
	return mi


func _cyl(parent: Node3D, radius: float, length: float, at: Vector3, mat: Material, rot: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = length
	cm.radial_segments = 10
	mi.mesh = cm
	mi.material_override = mat
	mi.position = at
	mi.rotation = rot
	parent.add_child(mi)


func _build_visual() -> void:
	_visual = Node3D.new()
	add_child(_visual)
	var olive: StandardMaterial3D = FX.make_mat(Color(0.29, 0.33, 0.17))
	var dark: StandardMaterial3D = FX.make_mat(Color(0.09, 0.09, 0.08))
	var era: StandardMaterial3D = FX.make_mat(Color(0.36, 0.39, 0.22))

	_box(_visual, Vector3(2.5, 0.8, 5.4), Vector3(0, 1.0, 0), olive)
	_box(_visual, Vector3(2.5, 0.15, 1.5), Vector3(0, 1.15, -2.9), olive, Vector3(0.55, 0, 0))
	_box(_visual, Vector3(2.3, 0.18, 1.5), Vector3(0, 1.5, 1.9), dark)
	for i in 5:
		_box(_visual, Vector3(1.8, 0.04, 0.1), Vector3(0, 1.62, 1.35 + i * 0.27), olive)
	for side in [-1.0, 1.0]:
		_box(_visual, Vector3(0.65, 0.75, 6.0), Vector3(side * 1.45, 0.55, 0), dark)
		_box(_visual, Vector3(0.75, 0.12, 6.1), Vector3(side * 1.45, 1.0, 0), olive)
		for i in 6:
			_cyl(_visual, 0.36, 0.72, Vector3(side * 1.45, 0.42, -2.4 + i * 0.96), olive, Vector3(0, 0, PI / 2))
		for i in 6:
			_box(_visual, Vector3(0.14, 0.38, 0.65), Vector3(side * 1.86, 0.92, -2.1 + i * 0.82), era)
	for i in 4:
		_box(_visual, Vector3(0.52, 0.16, 0.45), Vector3(-0.9 + i * 0.6, 1.42, -2.35), era, Vector3(0.3, 0, 0))

	_turret = Node3D.new()
	_turret.position = Vector3(0, 1.6, 0.2)
	_visual.add_child(_turret)
	_box(_turret, Vector3(2.1, 0.7, 2.5), Vector3(0, 0.4, 0), olive)
	_box(_turret, Vector3(1.5, 0.55, 0.8), Vector3(0, 0.35, 1.55), olive)
	_cyl(_turret, 0.38, 0.22, Vector3(0.5, 0.85, 0.3), dark, Vector3.ZERO)
	for side in [-1.0, 1.0]:
		_box(_turret, Vector3(0.6, 0.45, 0.35), Vector3(side * 0.72, 0.4, -1.35), era, Vector3(0, -side * 0.45, 0))
		for i in 3:
			_box(_turret, Vector3(0.18, 0.4, 0.55), Vector3(side * 1.14, 0.4, -0.7 + i * 0.65), era)
	_cyl(_turret, 0.025, 2.2, Vector3(-0.8, 1.85, 1.1), dark, Vector3.ZERO)

	_gun = Node3D.new()
	_gun.position = Vector3(0, 0.4, -1.25)
	_turret.add_child(_gun)
	_box(_gun, Vector3(0.6, 0.45, 0.45), Vector3.ZERO, olive)
	_cyl(_gun, 0.12, 3.8, Vector3(0, 0, -2.0), olive, Vector3(PI / 2, 0, 0))
	_cyl(_gun, 0.18, 0.4, Vector3(0, 0, -3.95), dark, Vector3(PI / 2, 0, 0))

	_warn_mat = FX.make_mat(Color(0.25, 0.02, 0.02))
	_box(_turret, Vector3(0.16, 0.16, 0.16), Vector3(-0.5, 0.85, -0.5), _warn_mat)
	_warn_light = OmniLight3D.new()
	_warn_light.light_color = Color(1, 0.05, 0.02)
	_warn_light.omni_range = 7.0
	_warn_light.position = Vector3(-0.5, 1.1, -0.5)
	_warn_light.visible = false
	_turret.add_child(_warn_light)


func _physics_process(delta: float) -> void:
	if destroyed:
		return
	_patrol(delta)
	_track_drone(delta)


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


func _track_drone(delta: float) -> void:
	_scan_t += delta
	var drone := _find_drone()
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
	if now_locked and not _locked:
		get_tree().call_group("procedural_audio", "play_beep", "warning")
	_locked = now_locked
	var blink := _locked and fmod(_scan_t, 0.4) < 0.2
	_warn_light.visible = blink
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
	var tracer := _box(self, Vector3(0.07, 0.07, 1.6), Vector3.ZERO, mat)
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
	var mult: float = ARMOR[zone]
	hp -= maxf(0.0, damage) * mult
	get_tree().call_group("procedural_audio", "play_impact", clampf(damage * mult / 100.0, 0.2, 1.0))
	var killed := hp <= 0.0
	if killed:
		destroyed = true
		hp = 0.0
		call_deferred("_cook_off", impulse)
		var bus := get_node_or_null("/root/EventBus")
		if bus != null and bus.has_signal("entity_destroyed"):
			bus.emit_signal("entity_destroyed", "tank", global_position, POINTS)
	return {"hit": true, "destroyed": killed, "entity_type": "tank", "points": POINTS if killed else 0, "armor_zone": zone}


func _cook_off(impulse: Vector3) -> void:
	_warn_light.visible = false
	_locked = false
	var burnt := Color(0.035, 0.03, 0.028)
	for mi in _visual.find_children("*", "MeshInstance3D", true, false):
		var mat := (mi as MeshInstance3D).material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color = burnt
	FX.spawn(get_parent(), global_position + Vector3.UP * 1.8, 7.0, true)
	_throw_turret(impulse)
	_start_fire()
	get_tree().create_timer(RESPAWN_TIME).timeout.connect(_respawn)


func _throw_turret(impulse: Vector3) -> void:
	var body := RigidBody3D.new()
	body.collision_layer = 64
	body.collision_mask = 1 | 4
	body.mass = 8.0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.2, 0.8, 2.6)
	cs.shape = box
	cs.position.y = 0.4
	body.add_child(cs)
	var xf := _turret.global_transform
	_turret_shape.disabled = true
	_visual.remove_child(_turret)
	_turret.transform = Transform3D.IDENTITY
	body.add_child(_turret)
	body.top_level = true
	body.transform = xf
	body.linear_velocity = Vector3(randf_range(-3, 3), randf_range(13, 17), randf_range(-3, 3)) + impulse.limit_length(4.0)
	body.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-4, 4), randf_range(-6, 6))
	get_parent().add_child(body)
	get_tree().create_timer(RESPAWN_TIME).timeout.connect(body.queue_free)


func _start_fire() -> void:
	var fire: CPUParticles3D = FX.make_particles(30, 0.9, 0.3, Color(1.0, 0.45, 0.05), true)
	fire.direction = Vector3.UP
	fire.spread = 20.0
	fire.initial_velocity_min = 1.0
	fire.initial_velocity_max = 3.0
	fire.gravity = Vector3(0, 1.5, 0)
	fire.emission_sphere_radius = 0.9
	fire.position.y = 1.6
	_visual.add_child(fire)
	fire.emitting = true
	var smoke: CPUParticles3D = FX.make_particles(36, 4.5, 0.6, Color(0.05, 0.05, 0.05, 0.85), false)
	smoke.direction = Vector3.UP
	smoke.spread = 14.0
	smoke.initial_velocity_min = 1.5
	smoke.initial_velocity_max = 3.0
	smoke.gravity = Vector3(0.3, 0.7, 0)
	smoke.position.y = 2.4
	_visual.add_child(smoke)
	smoke.emitting = true
	var glow := OmniLight3D.new()
	glow.light_color = Color(1.0, 0.45, 0.1)
	glow.light_energy = 2.5
	glow.omni_range = 10.0
	glow.position.y = 2.2
	_visual.add_child(glow)


func _respawn() -> void:
	_visual.queue_free()
	_turret_shape.disabled = false
	_turret_shape.rotation = Vector3.ZERO
	_build_visual()
	hp = MAX_HP
	_lock_time = 0.0
	destroyed = false
	_reset_position()
