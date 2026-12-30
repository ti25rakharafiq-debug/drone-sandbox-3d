class_name WatercraftManager
extends Node3D
## 7 sampan (sungai + tepi danau), 5 speedboat (danau), 4 feri/kargo (laut).

const Life = preload("res://scripts/visuals/v6_10_life.gd")
const FX_PATH: String = "res://scripts/combat/explosion_fx.gd"
const LAKE_CENTER: Vector2 = Vector2(-816.0, 544.0)
const SEA_LANES: Array[float] = [1380.0, 1520.0, 1660.0]
const SPEED_RADII: Array[float] = [121.0, 170.0, 218.0, 122.0, 170.0]

var _vessels: Array = []
var _height_fn: Callable = Callable()
var _clock: float = 0.0
var _lake_y: float = 0.0
var _river_y: float = 0.0
var _sea_y: float = 0.0
var _quad_cache: Dictionary = {}
var _ramp_cache: Dictionary = {}


class Vessel extends StaticBody3D:
	const VIEW_SMALL: float = 340.0
	const VIEW_BIG: float = 580.0

	var hp: float = 60.0
	var max_hp: float = 60.0
	var is_destroyed: bool = false
	var destroyed: bool = false
	var vehicle_type: String = "sampan"
	var entity_type: String = "boat"
	var slot: int = 0
	var points: int = 120
	var blast_scale: float = 0.8
	var respawn_time: float = 25.0
	var half_extents: Vector3 = Vector3(3.0, 1.0, 1.2)
	var model: MeshInstance3D
	var wake: MeshInstance3D
	var fire: CPUParticles3D
	var smoke: CPUParticles3D
	var paint_mat: StandardMaterial3D
	var burnt_mat: StandardMaterial3D
	var fx_script: GDScript
	var timer: float = 0.0
	var wreck_age: float = 0.0
	var idle_t: float = 0.0

	func _ready() -> void:
		collision_layer = 8
		collision_mask = 0
		add_to_group("damageable")
		add_to_group("vehicles")
		add_to_group("boats")

	func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
		var dealt: float = 0.0
		if not is_destroyed and damage > 0.0:
			dealt = damage
			if source_type == "drone_kinetic" or damage >= 20.0:
				dealt = maxf(damage * 2.5, 40.0)
			_take_damage(dealt)
		return {
			"hit": dealt > 0.0,
			"damage": dealt,
			"hp": hp,
			"destroyed": is_destroyed,
			"points": points if is_destroyed and dealt > 0.0 else 0,
			"position": hit_pos,
			"impulse": impulse,
		}

	func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
		if is_destroyed:
			return 0
		var dist: float = get_blast_distance(blast_origin)
		var reach: float = maxf(force, 14.0)
		if dist > reach:
			return 0
		_take_damage(damage * clampf(1.0 - 0.6 * dist / reach, 0.4, 1.0))
		return 1 if is_destroyed else 0

	func get_blast_distance(pos: Vector3) -> float:
		var local: Vector3 = to_local(pos) if is_inside_tree() else pos - position
		var low: Vector3 = Vector3(-half_extents.x, -0.5, -half_extents.z)
		var high: Vector3 = Vector3(half_extents.x, half_extents.y * 2.0, half_extents.z)
		return local.distance_to(local.clamp(low, high))

	func reset() -> void:
		hp = max_hp
		is_destroyed = false
		destroyed = false
		timer = 0.0
		wreck_age = 0.0
		model.material_override = paint_mat
		model.position = Vector3.ZERO
		model.rotation = Vector3.ZERO
		fire.emitting = false
		smoke.emitting = false
		if wake != null:
			wake.visible = true
		for extra: Node3D in model.get_children():
			extra.visible = true

	## Dipanggil manager saat bangkai: miring dan turun perlahan, lalu respawn.
	func tick_wreck(delta: float) -> void:
		timer -= delta
		wreck_age = minf(wreck_age + delta / 6.0, 1.0)
		model.rotation = Vector3(0.28 * wreck_age, 0.0, -0.10 * wreck_age)
		model.position.y = -0.35 * half_extents.y * wreck_age
		if timer <= 0.0:
			reset()

	func _take_damage(amount: float) -> void:
		hp = maxf(hp - amount, 0.0)
		if hp <= 0.0:
			_destroy()

	func _destroy() -> void:
		is_destroyed = true
		destroyed = true
		timer = respawn_time
		wreck_age = 0.0
		model.material_override = burnt_mat
		for extra: Node3D in model.get_children():
			extra.visible = false
		fire.emitting = true
		smoke.emitting = true
		if wake != null:
			wake.visible = false
		if not is_inside_tree():
			return
		var at: Vector3 = global_position
		if fx_script != null:
			fx_script.call("spawn_target_blast", get_parent(), at + Vector3.UP * 1.5, "vehicle", blast_scale)
			fx_script.call("spawn_smoke_column", get_parent(), at + Vector3.UP * 2.0, 7.0, blast_scale)
			fx_script.call("play_sound", get_tree(), "large", 1.1)
		var bus: Node = get_node_or_null("/root/EventBus")
		if bus != null and bus.has_signal("entity_destroyed"):
			bus.emit_signal("entity_destroyed", "boat", at, points)


func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for old: Vessel in _vessels:
		old.queue_free()
	_vessels.clear()
	_height_fn = height_fn
	_clock = 0.0
	var lake_v: Variant = world_data.get("lake_water_y", 0.0)
	var river_v: Variant = world_data.get("river_water_y", 0.0)
	var sea_v: Variant = world_data.get("sea_level", 0.0)
	_lake_y = float(lake_v)
	_river_y = float(river_v)
	_sea_y = float(sea_v)

	var fx: GDScript = null
	if ResourceLoader.exists(FX_PATH):
		var loaded: GDScript = load(FX_PATH) as GDScript
		if loaded != null and loaded.can_instantiate():
			fx = loaded

	var paint: StandardMaterial3D = StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.roughness = 0.65
	var burnt: StandardMaterial3D = StandardMaterial3D.new()
	burnt.albedo_color = Color(0.045, 0.038, 0.032)
	burnt.roughness = 1.0

	var sampan_colors: Array[Color] = [Color("#8a5a2b"), Color("#6e4420"), Color("#9c6b34")]
	for i in range(7):
		var mesh: ArrayMesh = _sampan_mesh(sampan_colors[i % 3], i % 2 == 0)
		_spawn("sampan", i, mesh, Vector3(5.8, 1.4, 1.8), 45.0, 100, 0.7, 25.0, fx, paint, burnt)
	for i in range(5):
		var stripe: Color = Color("#d62828") if i % 2 == 0 else Color("#1d5fbf")
		_spawn("speedboat", i, _speedboat_mesh(stripe), Vector3(6.6, 1.8, 2.4), 60.0, 180, 0.9, 25.0, fx, paint, burnt)
	for i in range(4):
		var cargo: bool = i % 2 == 1
		var hull: Color = Color("#8c2f24") if cargo else Color("#1f4e79")
		_spawn("ferry_cargo", i, _ferry_mesh(hull, cargo), Vector3(32.0, 6.0, 9.0), 160.0, 400, 2.2, 30.0, fx, paint, burnt)
	v6_10_refresh()
	_update_all(0.0, true)


var _v6_blobs: MultiMeshInstance3D

func v6_10_refresh() -> void:
	_v6_blobs = Life.blobs(self, _vessels.size())

## Oleng ombak + Fake AO, hanya untuk kapal dekat di depan kamera.
func _v6_sway(v: Vessel, index: int, cam: Camera3D) -> void:
	var rel: Vector3 = v.global_position - cam.global_position
	var near: bool = rel.length_squared() < 22500.0 and rel.dot(-cam.global_transform.basis.z) > 0.0
	var size_xz: Vector2 = Vector2.ZERO
	var amp: float = 0.012 if v.vehicle_type == "ferry_cargo" else 0.045
	if near:
		v.model.rotation = Vector3(sin(_clock * 1.3 + float(index)) * amp, 0.0, sin(_clock * 0.9 + float(index) * 2.0) * amp * 0.4)
		size_xz = Vector2(v.half_extents.x * 2.3, v.half_extents.z * 3.0)
	else:
		v.model.rotation = Vector3.ZERO
	Life.put(_v6_blobs, index, v.position + Vector3(0.0, 0.07, 0.0), size_xz, v.rotation.y)


var _rig: Node

func _v50_cam_call(method: String, fallback: Vector3) -> Vector3:
	if not is_instance_valid(_rig):
		_rig = get_tree().get_first_node_in_group("camera_rig")
	if _rig != null and _rig.has_method(method):
		return _rig.call(method)
	return fallback

var _cam: Camera3D

func _v50_camera() -> Camera3D:
	if not is_instance_valid(_cam) or not _cam.current:
		_cam = get_viewport().get_camera_3d()
	return _cam

func _v50_fleet_asleep() -> bool:
	var cam := _v50_camera()
	if cam == null:
		return false
	var p: Vector3 = _v50_cam_call("get_cam_pos", cam.global_position)
	var c := Vector2(p.x, p.z)
	var river := c.distance_to(c.clamp(Vector2(-856.0, 782.0), Vector2(-776.0, 1207.0)))
	return c.distance_to(LAKE_CENTER) > 510.0 and c.y < 990.0 and river > 220.0

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_clock += delta
	var asleep := _v50_fleet_asleep()
	visible = not asleep
	if asleep:
		for v: Vessel in _vessels:
			if v.is_destroyed:
				v.tick_wreck(delta)
	else:
		_update_all(delta, false)
	VehicleActor.perf_ms("boat", t0)

func _near(v: Vessel, cp: Vector3) -> bool:
	var c := Vector2(cp.x, cp.z)
	if v.vehicle_type == "ferry_cargo":
		var mid := -900.0 + 600.0 * float(v.slot)
		var p := Vector2(clampf(c.x, mid - 500.0, mid + 500.0), SEA_LANES[v.slot % SEA_LANES.size()])
		return c.distance_to(p) < 260.0
	if v.vehicle_type == "sampan" and v.slot < 6:
		return c.distance_to(Vector2(v.position.x, v.position.z)) < 320.0
	return c.distance_to(LAKE_CENTER) < 515.0


func trigger_blast_in_radius(blast_origin: Vector3, radius: float, force: float = 18.0, damage: float = 100.0) -> int:
	var count: int = 0
	if radius <= 0.0:
		return count
	for v: Vessel in _vessels:
		if v.is_destroyed:
			continue
		var dist: float = v.get_blast_distance(blast_origin)
		if dist > radius:
			continue
		var scaled: float = damage * clampf(1.0 - 0.6 * dist / radius, 0.4, 1.0)
		v.on_blast_hit(blast_origin, maxf(force, radius), scaled)
		if v.is_destroyed:
			count += 1
	return count


func reset_all() -> void:
	for v: Vessel in _vessels:
		v.reset()
	_clock = 0.0
	_update_all(0.0, true)


func _spawn(kind: String, slot: int, mesh: ArrayMesh, size: Vector3, hit_points: float, score: int, blast: float, respawn: float, fx: GDScript, paint: StandardMaterial3D, burnt: StandardMaterial3D) -> Vessel:
	var big: bool = kind == "ferry_cargo"
	var view: float = Vessel.VIEW_BIG if big else Vessel.VIEW_SMALL
	var v: Vessel = Vessel.new()
	v.name = "%s_%d" % [kind, slot]
	v.vehicle_type = kind
	v.slot = slot
	v.hp = hit_points
	v.max_hp = hit_points
	v.points = score
	v.blast_scale = blast
	v.respawn_time = respawn
	v.half_extents = size * 0.5
	v.fx_script = fx
	v.paint_mat = paint
	v.burnt_mat = burnt

	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = paint
	mi.visibility_range_end = view
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.add_child(mi)
	v.model = mi
	mi.add_child(Life.lamps(v.half_extents))
	var factor: float = 2.4 if big else (1.0 if kind == "speedboat" else 0.5)
	v.wake = Life.wake(-v.half_extents.x, factor, 260.0 if big else 160.0)
	v.add_child(v.wake)

	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = box
	cs.position = Vector3(0.0, size.y * 0.5, 0.0)
	v.add_child(cs)

	var width: float = 2.0 if big else 0.6
	v.fire = _emitter(18, 0.8, width * 0.8, Color(1.0, 0.45, 0.05, 0.9), true, view, fx)
	v.fire.position = Vector3(0.0, size.y * 0.6, 0.0)
	v.add_child(v.fire)
	v.smoke = _emitter(26, 3.6, width * 1.4, Color(0.07, 0.065, 0.06, 0.85), false, view, fx)
	v.smoke.position = Vector3(0.0, size.y * 0.8, 0.0)
	v.add_child(v.smoke)

	add_child(v)
	_vessels.append(v)
	return v


func _update_all(delta: float, snap: bool) -> void:
	var cam: Camera3D = null
	if not snap and is_inside_tree():
		cam = _v50_camera()
	for v: Vessel in _vessels:
		if v.is_destroyed:
			v.visible = true
			v.tick_wreck(delta)
			Life.put(_v6_blobs, _vessels.find(v), v.position, Vector2.ZERO, 0.0)
			continue
		var step: float = delta
		if cam != null:
			if not _near(v, cam.global_position):
				v.visible = false
				continue
			v.visible = true
			var dist: float = cam.global_position.distance_to(v.global_position)
			if dist > 680.0:
				continue
			var interval: float = 0.25 if dist > 420.0 else (0.05 if dist > 350.0 else 0.0)
			v.idle_t += delta
			if v.idle_t < interval:
				continue
			step = v.idle_t
			v.idle_t = 0.0
		var pos: Vector3 = v.position
		var dir: Vector2 = Vector2.RIGHT
		var i: int = v.slot
		if v.vehicle_type == "sampan" and i < 6:
			# Enam sampan seragam fasenya, jarak pusat 73 m: tidak pernah berdempetan
			var z: float = 812.0 + 73.0 * float(i) + 30.0 * sin(_clock * 0.11)
			var x: float = _river_x(z)
			var sign_v: float = 1.0 if cos(_clock * 0.11) >= 0.0 else -1.0
			dir = Vector2(_river_x(z + 1.0) - x, 1.0) * sign_v
			pos = Vector3(x, _river_surface(x, z), z)
		elif v.vehicle_type == "sampan":
			# Satu sampan di tepi dalam danau, di luar lintasan speedboat
			var a: float = PI + 0.22 * sin(_clock * 0.06)
			pos = Vector3(LAKE_CENTER.x + cos(a) * 255.0, _lake_y, LAKE_CENTER.y + sin(a) * 255.0)
			dir = Vector2(-sin(a), cos(a)) * (1.0 if cos(_clock * 0.06) >= 0.0 else -1.0)
		elif v.vehicle_type == "speedboat":
			var radius: float = SPEED_RADII[i]
			var a: float = TAU * float(i) / 5.0 + _clock * 0.12
			pos = Vector3(LAKE_CENTER.x + cos(a) * radius, _lake_y, LAKE_CENTER.y + sin(a) * radius)
			dir = Vector2(-sin(a), cos(a))
		else:
			# Pusat berjarak 600 m dan fase sama: antarfery selalu >= 600 m
			var lane: int = i % SEA_LANES.size()
			var x: float = -900.0 + 600.0 * float(i) + 500.0 * sin(_clock * 0.018)
			pos = Vector3(x, _sea_y, SEA_LANES[lane])
			dir = Vector2(1.0 if cos(_clock * 0.018) >= 0.0 else -1.0, 0.0)
		var yaw: float = atan2(-dir.y, dir.x)
		if not snap:
			yaw = lerp_angle(v.rotation.y, yaw, minf(step * 1.6, 1.0))
		pos.y += sin(_clock * 1.7 + float(i)) * 0.06
		v.position = pos
		v.rotation.y = yaw
		if cam != null:
			_v6_sway(v, _vessels.find(v), cam)


func _river_x(z: float) -> float:
	return -816.0 + 40.0 * sin((z - 544.0) / 110.0)


func _river_surface(x: float, z: float) -> float:
	var y: float = _river_y
	if _height_fn.is_valid():
		var h: Variant = _height_fn.call(x, z)
		if typeof(h) == TYPE_FLOAT or typeof(h) == TYPE_INT:
			y = maxf(y, float(h) + 0.15)
	return y


func _emitter(amount: int, life: float, size: float, color: Color, is_fire: bool, view: float, fx: GDScript) -> CPUParticles3D:
	var p: CPUParticles3D = CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.emitting = false
	p.direction = Vector3.UP
	p.spread = 25.0 if is_fire else 14.0
	p.initial_velocity_min = 1.2
	p.initial_velocity_max = 3.0
	p.gravity = Vector3(0.3, 0.7, 0.1)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = size
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.6
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_range_end = view
	var key: String = "%s_%.2f_%s" % [color.to_html(), size, is_fire]
	if not _ramp_cache.has(color):
		var ramp: Gradient = Gradient.new()
		ramp.set_color(0, color)
		ramp.set_color(1, Color(color.r, color.g, color.b, 0.0))
		_ramp_cache[color] = ramp
	p.color_ramp = _ramp_cache[color]
	if _quad_cache.has(key):
		p.mesh = _quad_cache[key]
		return p
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE * size * 2.0
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	if is_fire:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	if fx != null:
		var tex: Variant = fx.call("soft_texture")
		if tex is Texture2D:
			mat.albedo_texture = tex
	quad.material = mat
	_quad_cache[key] = quad
	p.mesh = quad
	return p


func _make_wake() -> MeshInstance3D:
	var verts: PackedVector3Array = PackedVector3Array([
		Vector3(-3.0, 0.12, 0.0), Vector3(-12.0, 0.12, -2.4), Vector3(-12.0, 0.12, 2.4),
	])
	var colors: PackedColorArray = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.7), Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.0),
	])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 450.0
	return mi


# ------------------------------------------------------------------ mesh ---
# Haluan menghadap +X. Setiap part: [PrimitiveMesh, Transform3D, Color]

func _box_part(size: Vector3, pos: Vector3, color: Color) -> Array:
	var m: BoxMesh = BoxMesh.new()
	m.size = size
	return [m, Transform3D(Basis.IDENTITY, pos), color]


func _bow_part(length: float, height: float, width: float, pos: Vector3, color: Color) -> Array:
	var m: PrismMesh = PrismMesh.new()
	m.size = Vector3(width, length, height)
	# Puncak prisma (+Y) diarahkan ke +X, tebal prisma menjadi tinggi lambung
	var basis_v: Basis = Basis(Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
	return [m, Transform3D(basis_v, pos + Vector3(length * 0.5, 0.0, 0.0)), color]


func _cyl_part(radius: float, height: float, pos: Vector3, color: Color) -> Array:
	var m: CylinderMesh = CylinderMesh.new()
	m.top_radius = radius * 0.85
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 8
	m.rings = 0
	return [m, Transform3D(Basis.IDENTITY, pos), color]


func _compose_mesh(parts: Array) -> ArrayMesh:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	for part: Array in parts:
		var prim: PrimitiveMesh = part[0]
		var xf: Transform3D = part[1]
		var color: Color = part[2]
		var src: Array = prim.get_mesh_arrays()
		var sv: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
		var sn: PackedVector3Array = src[Mesh.ARRAY_NORMAL]
		var si: PackedInt32Array = src[Mesh.ARRAY_INDEX]
		var nb: Basis = xf.basis.inverse().transposed()
		var flip: bool = xf.basis.determinant() < 0.0
		for t in range(0, si.size(), 3):
			var order: Array[int] = [si[t], si[t + 1], si[t + 2]]
			if flip:
				order = [si[t], si[t + 2], si[t + 1]]
			for k: int in order:
				verts.append(xf * sv[k])
				normals.append((nb * sn[k]).normalized())
				colors.append(color)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _sampan_mesh(wood: Color, roofed: bool) -> ArrayMesh:
	var dark: Color = wood.darkened(0.35)
	var parts: Array = [
		_box_part(Vector3(4.2, 0.5, 1.6), Vector3(-0.4, 0.3, 0.0), wood),
		_bow_part(1.3, 0.5, 1.6, Vector3(1.7, 0.3, 0.0), wood),
		_box_part(Vector3(4.2, 0.14, 0.14), Vector3(-0.4, 0.62, 0.78), dark),
		_box_part(Vector3(4.2, 0.14, 0.14), Vector3(-0.4, 0.62, -0.78), dark),
		_box_part(Vector3(0.3, 0.1, 1.5), Vector3(-1.6, 0.6, 0.0), dark),
		_box_part(Vector3(0.3, 0.1, 1.5), Vector3(0.9, 0.6, 0.0), dark),
		_box_part(Vector3(0.3, 0.6, 0.4), Vector3(0.2, 0.85, 0.0), Color("#2f6f8f")),
		_box_part(Vector3(0.3, 0.3, 0.3), Vector3(0.2, 1.3, 0.0), Color("#c58c65")),
	]
	for side: float in [-0.81, 0.81]:
		parts.append(_box_part(Vector3(4.2, 0.09, 0.04), Vector3(-0.4, 0.42, side), wood.lightened(0.28)))
		parts.append(_box_part(Vector3(4.2, 0.09, 0.04), Vector3(-0.4, 0.18, side), Color("#7a2e22")))
	if roofed:
		for z: float in [-0.65, 0.65]:
			parts.append(_box_part(Vector3(0.08, 1.1, 0.08), Vector3(-1.7, 1.1, z), dark))
			parts.append(_box_part(Vector3(0.08, 1.1, 0.08), Vector3(-0.5, 1.1, z), dark))
		parts.append(_box_part(Vector3(1.8, 0.14, 1.7), Vector3(-1.1, 1.7, 0.0), Color("#b89a54")))
	return _compose_mesh(parts)


func _speedboat_mesh(stripe: Color) -> ArrayMesh:
	var white: Color = Color(0.94, 0.95, 0.96)
	return _compose_mesh([
		_box_part(Vector3(4.6, 0.8, 2.3), Vector3(-0.7, 0.45, 0.0), white),
		_bow_part(1.9, 0.8, 2.3, Vector3(1.6, 0.45, 0.0), white),
		_box_part(Vector3(4.6, 0.22, 2.36), Vector3(-0.7, 0.55, 0.0), stripe),
		_box_part(Vector3(2.0, 0.1, 1.7), Vector3(-1.6, 0.9, 0.0), Color("#4a3424")),
		_box_part(Vector3(1.2, 0.35, 1.9), Vector3(0.6, 1.02, 0.0), white),
		_box_part(Vector3(0.12, 0.55, 1.8), Vector3(0.95, 1.45, 0.0), Color("#223f55")),
		_box_part(Vector3(0.7, 0.9, 0.9), Vector3(-3.2, 0.65, 0.0), Color("#1c1d20")),
	])


func _ferry_mesh(hull: Color, cargo: bool) -> ArrayMesh:
	var white: Color = Color(0.91, 0.92, 0.90)
	var glass: Color = Color("#1f3a4d")
	var parts: Array = [
		_box_part(Vector3(26.0, 3.0, 9.0), Vector3(-3.0, 1.3, 0.0), hull),
		_bow_part(6.0, 3.0, 9.0, Vector3(10.0, 1.3, 0.0), hull),
		_box_part(Vector3(26.0, 0.3, 9.2), Vector3(-3.0, 2.9, 0.0), Color("#6b6f73")),
		# Jembatan kapten di buritan
		_box_part(Vector3(5.0, 3.0, 7.0), Vector3(-12.0, 4.5, 0.0), white),
		_box_part(Vector3(3.8, 1.6, 6.0), Vector3(-11.8, 6.8, 0.0), white),
		_box_part(Vector3(0.15, 0.8, 5.6), Vector3(-9.85, 6.9, 0.0), glass),
		_cyl_part(0.7, 3.2, Vector3(-13.0, 9.0, 0.0), Color("#c0392b")),
		_cyl_part(0.72, 0.6, Vector3(-13.0, 10.4, 0.0), Color("#222222")),
	]
	parts.append(_box_part(Vector3(26.1, 0.5, 9.1), Vector3(-3.0, 0.3, 0.0), Color("#3a1c18")))
	if cargo:
		var colors: Array[Color] = [Color("#d1495b"), Color("#2e86ab"), Color("#edae49"), Color("#3c8d5a")]
		for i in range(4):
			for side: float in [-1.0, 1.0]:
				var x: float = -6.5 + 4.4 * float(i)
				var tint: int = (i + (1 if side > 0.0 else 0)) % 4
				parts.append(_box_part(Vector3(4.0, 2.2, 3.6), Vector3(x, 4.15, side * 2.0), colors[tint]))
		parts.append(_box_part(Vector3(4.0, 2.0, 3.6), Vector3(-2.1, 6.25, 0.0), colors[2]))
	else:
		parts.append(_box_part(Vector3(17.0, 2.4, 7.6), Vector3(0.0, 4.2, 0.0), white))
		parts.append(_box_part(Vector3(16.0, 0.9, 7.7), Vector3(0.0, 4.5, 0.0), glass))
		parts.append(_box_part(Vector3(18.0, 0.25, 8.2), Vector3(0.0, 5.55, 0.0), Color("#e07a1f")))
		for i in range(5):
			parts.append(_box_part(Vector3(1.6, 0.8, 0.9), Vector3(-5.0 + 2.8 * float(i), 6.1, 2.4), Color("#d1495b")))
	return _compose_mesh(parts)
