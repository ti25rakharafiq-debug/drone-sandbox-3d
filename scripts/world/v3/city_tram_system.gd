class_name CityTramSystem
extends Node3D
## Tram permukaan ala London: loop x/z = ±160 (searah jarum jam) dan shuttle z = -240.

const RAIL_Y: float = 2.09
const WIRE_Y: float = 7.4
const GAUGE_HALF: float = 0.75
const LOOP_HALF: float = 160.0
const FILLET: float = 12.0
const SHUTTLE_Z: float = -240.0
const SHUTTLE_X: float = 210.0
const SPEED: float = 8.5
const CAR_SPACING: float = 8.0
const TRAM_HALF_LEN: float = 7.75
const STATIC_RANGE: float = 200.0
const TRAM_RANGE: float = 170.0
const CHUNK: float = 80.0
const V607 := preload("res://scripts/visuals/v6_07_transit.gd")

class TramCar extends AnimatableBody3D:
	## Tram tidak bisa hancur: benturan hanya dilaporkan.
	func apply_drone_impact(damage: float, hit_pos: Vector3, _impulse: Vector3, source_type: String) -> Dictionary:
		return {"hit": true, "destroyed": false, "damage": damage, "position": hit_pos, "source": source_type}

	func on_blast_hit(_blast_origin: Vector3, _force: float, _damage: float = 100.0) -> int:
		return 0

var _loop_points: PackedVector3Array = PackedVector3Array()
var _loop_dist: PackedFloat32Array = PackedFloat32Array()
var _loop_length: float = 0.0
var _loop_stops: PackedFloat32Array = PackedFloat32Array()
var _trams: Array[Dictionary] = []
var _mats: Dictionary = {}
var _batches: Dictionary = {}
var _static_body: StaticBody3D
var _ground: Object
var _ground_seed: int = 20261226
var _feet: PackedVector3Array = PackedVector3Array()


func build(world_seed: int, _terrain: Object) -> Node3D:
	name = "CityTramSystem"
	_ground = _terrain
	_ground_seed = world_seed
	_feet = PackedVector3Array()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_trams.clear()
	_batches.clear()
	_static_body = StaticBody3D.new()
	_static_body.name = "TramStatic"
	_static_body.collision_layer = 1
	_static_body.collision_mask = 0
	add_child(_static_body)
	_build_loop_path()
	_build_tracks()
	_build_catenary()
	_build_halts()
	_commit_batches()
	_build_trams(world_seed)
	set_meta("v6_07_feet", _feet)
	set_meta("v6_07_ao_size", 1.1)
	V607.decorate(self, _ground, _ground_seed)
	return self


func _pole_foot(base: Vector3) -> void:
	var foot: float = V607.foot_y(_ground, _ground_seed, base.x, base.z, 0.1, 2.0)
	_collider(Vector3(base.x, (foot + 7.75) * 0.5, base.z), Vector3(0.2, 7.75 - foot, 0.2))
	_feet.append(Vector3(base.x, foot + V607.FOOT_SINK, base.z))


# ---------- Jalur ----------
func _build_loop_path() -> void:
	_loop_points = PackedVector3Array()
	var a: float = LOOP_HALF - FILLET
	var corners: Array[Vector2] = [Vector2(a, -a), Vector2(a, a), Vector2(-a, a), Vector2(-a, -a)]
	var starts: Array[Vector2] = [Vector2(-a, -LOOP_HALF), Vector2(LOOP_HALF, -a), Vector2(a, LOOP_HALF), Vector2(-LOOP_HALF, a)]
	var ends: Array[Vector2] = [Vector2(a, -LOOP_HALF), Vector2(LOOP_HALF, a), Vector2(-a, LOOP_HALF), Vector2(-LOOP_HALF, -a)]
	for side in range(4):
		var steps: int = ceili(starts[side].distance_to(ends[side]) / 4.0)
		for i in range(steps):
			var p: Vector2 = starts[side].lerp(ends[side], float(i) / float(steps))
			_loop_points.append(Vector3(p.x, RAIL_Y, p.y))
		for i in range(8):
			var angle: float = -PI * 0.5 + PI * 0.5 * float(side) + PI * 0.5 * float(i) / 8.0
			var q: Vector2 = corners[side] + Vector2(cos(angle), sin(angle)) * FILLET
			_loop_points.append(Vector3(q.x, RAIL_Y, q.y))
	_loop_points.append(_loop_points[0])
	_loop_dist = PackedFloat32Array([0.0])
	for i in range(1, _loop_points.size()):
		_loop_dist.append(_loop_dist[i - 1] + _loop_points[i - 1].distance_to(_loop_points[i]))
	_loop_length = _loop_dist[_loop_dist.size() - 1]
	_loop_stops = PackedFloat32Array([
		_closest_distance(Vector3(18.0, RAIL_Y, -LOOP_HALF)),
		_closest_distance(Vector3(LOOP_HALF, RAIL_Y, 18.0)),
		_closest_distance(Vector3(-LOOP_HALF, RAIL_Y, 18.0)),
	])


func _closest_distance(target: Vector3) -> float:
	var best: float = INF
	var result: float = 0.0
	for i in range(_loop_points.size() - 1):
		var p: Vector3 = Geometry3D.get_closest_point_to_segment(target, _loop_points[i], _loop_points[i + 1])
		var d: float = p.distance_squared_to(target)
		if d < best:
			best = d
			result = _loop_dist[i] + _loop_points[i].distance_to(p)
	return result


func _sample_loop(distance: float) -> Vector3:
	var d: float = fposmod(distance, _loop_length)
	var index: int = clampi(_loop_dist.bsearch(d, false) - 1, 0, _loop_points.size() - 2)
	var span: float = maxf(_loop_dist[index + 1] - _loop_dist[index], 0.001)
	return _loop_points[index].lerp(_loop_points[index + 1], (d - _loop_dist[index]) / span)


# ---------- Rel dan catenary ----------
func _build_tracks() -> void:
	var steel: StandardMaterial3D = _mat(Color(0.55, 0.57, 0.60), 0.0, 0.8, 0.35)
	var wood: StandardMaterial3D = _mat(Color(0.20, 0.17, 0.15))
	var wire: StandardMaterial3D = _mat(Color(0.05, 0.05, 0.05))
	var paths: Array[PackedVector3Array] = [_loop_points]
	var shuttle: PackedVector3Array = PackedVector3Array()
	var x: float = -SHUTTLE_X
	while x <= SHUTTLE_X:
		shuttle.append(Vector3(x, RAIL_Y, SHUTTLE_Z))
		x += 5.0
	paths.append(shuttle)
	for path: PackedVector3Array in paths:
		var carry: float = 0.0
		for i in range(path.size() - 1):
			var a: Vector3 = path[i]
			var b: Vector3 = path[i + 1]
			var length: float = a.distance_to(b)
			var dir: Vector3 = (b - a) / length
			var right: Vector3 = dir.cross(Vector3.UP)
			for side: float in [-1.0, 1.0]:
				var offset: Vector3 = right * (GAUGE_HALF * side)
				_segment("rail", a + offset, b + offset, Vector2(0.11, 0.09), steel)
			var bed: Vector3 = Vector3(0.0, -0.055, 0.0)
			_segment("bed", a + bed, b + bed, Vector2(2.6, 0.02), _mat(Color(0.16, 0.16, 0.17)))
			for edge: float in [-1.38, 1.38]:
				var lip: Vector3 = right * edge + Vector3(0.0, -0.035, 0.0)
				_segment("curb", a + lip, b + lip, Vector2(0.16, 0.06), _mat(Color(0.66, 0.64, 0.58)))
			var lift: Vector3 = Vector3(0.0, WIRE_Y - RAIL_Y, 0.0)
			_segment("wire", a + lift, b + lift, Vector2(0.03, 0.03), wire)
			while carry < length:
				var c: Vector3 = a + dir * carry + Vector3(0.0, -0.015, 0.0)
				_segment("sleeper", c - right * 1.1, c + right * 1.1, Vector2(0.22, 0.02), wood)
				carry += 1.2
			carry -= length


func _build_catenary() -> void:
	var metal: StandardMaterial3D = _mat(Color(0.18, 0.21, 0.22), 0.0, 0.6, 0.5)
	var lines: Array[Dictionary] = []
	for c: float in [-LOOP_HALF, LOOP_HALF]:
		lines.append({"along_x": true, "fixed": c, "half": 136.0})
		lines.append({"along_x": false, "fixed": c, "half": 136.0})
	lines.append({"along_x": true, "fixed": SHUTTLE_Z, "half": 208.0})
	for line: Dictionary in lines:
		var along_x: bool = line["along_x"]
		var fixed: float = line["fixed"]
		var half: float = line["half"]
		var t: float = -half
		var side: float = 1.0
		while t <= half:
			# Lewati persimpangan (jalan tiap 80 m) agar badan jalan bebas tiang.
			if absf(t - roundf(t / 80.0) * 80.0) >= 11.0:
				var center: Vector3 = Vector3(t, 0.0, fixed) if along_x else Vector3(fixed, 0.0, t)
				var out: Vector3 = Vector3(0.0, 0.0, side) if along_x else Vector3(side, 0.0, 0.0)
				var base: Vector3 = center + out * 8.0
				_segment("pole", Vector3(base.x, V607.foot_y(_ground, _ground_seed, base.x, base.z, 0.1, 2.0), base.z), base + Vector3(0.0, 7.75, 0.0), Vector2(0.18, 0.18), metal)
				_segment("arm", base + Vector3(0.0, 7.55, 0.0), center + Vector3(0.0, 7.55, 0.0), Vector2(0.07, 0.07), metal)
				_segment("arm", center + Vector3(0.0, 7.55, 0.0), center + Vector3(0.0, WIRE_Y, 0.0), Vector2(0.04, 0.04), metal)
				_pole_foot(base)
				side = -side
			t += 24.0


# ---------- Halte ----------
func _build_halts() -> void:
	_build_halt("HALTE BARAT", Vector3(-169.5, 2.0, 18.0), PI * 0.5)
	_build_halt("HALTE TIMUR", Vector3(169.5, 2.0, 18.0), -PI * 0.5)
	_build_halt("HALTE UTARA", Vector3(18.0, 2.0, -169.5), 0.0)
	_build_halt("HALTE SHUTTLE", Vector3(18.0, 2.0, -249.5), 0.0)


# Lokal: +Z menghadap rel, panjang halte sepanjang X.
func _build_halt(title: String, pos: Vector3, yaw: float) -> void:
	var halt: Node3D = Node3D.new()
	halt.name = title.capitalize().replace(" ", "")
	halt.position = pos
	halt.rotation.y = yaw
	add_child(halt)
	var red: StandardMaterial3D = _mat(Color(0.78, 0.12, 0.12))
	var grey: StandardMaterial3D = _mat(Color(0.45, 0.47, 0.50))
	var glass: StandardMaterial3D = _mat(Color(0.55, 0.75, 0.85, 0.3), 0.0, 0.2, 0.1)
	var sign_mat: StandardMaterial3D = _mat(Color(0.95, 0.93, 0.85), 0.5)
	_box(halt, Vector3(0.0, 0.08, 0.0), Vector3(7.0, 0.16, 2.2), grey)
	_box(halt, Vector3(0.0, 2.85, 0.0), Vector3(7.2, 0.14, 2.4), V607.canopy_material())
	_box(halt, Vector3(0.0, 2.75, 0.75), Vector3(6.2, 0.05, 0.12), V607.lamp_material())
	var low: float = V607.foot_y(_ground, _ground_seed, pos.x, pos.z, 1.1, 2.0) - pos.y
	_box(halt, Vector3(0.0, (low + 0.02) * 0.5, 0.0), Vector3(7.0, maxf(0.02 - low, 0.05), 2.2), _mat(Color(0.3, 0.3, 0.31)))
	_box(halt, Vector3(0.0, 2.96, 0.0), Vector3(6.6, 0.08, 1.8), grey)
	for px: float in [-3.2, 3.2]:
		_box(halt, Vector3(px, 1.46, -0.9), Vector3(0.1, 2.65, 0.1), grey)
	_box(halt, Vector3(0.0, 1.45, -0.95), Vector3(6.3, 2.2, 0.05), glass)
	_box(halt, Vector3(0.0, 0.65, -0.55), Vector3(4.0, 0.1, 0.5), red)
	for px: float in [-1.7, 1.7]:
		_box(halt, Vector3(px, 0.38, -0.55), Vector3(0.1, 0.45, 0.4), grey)
	_box(halt, Vector3(0.0, 2.55, 1.0), Vector3(3.2, 0.45, 0.08), sign_mat)
	var label: Label3D = Label3D.new()
	label.text = title
	label.font_size = 64
	label.pixel_size = 0.005
	label.modulate = Color(0.55, 0.05, 0.05)
	label.outline_size = 0
	label.position = Vector3(0.0, 2.55, 1.05)
	label.visibility_range_end = STATIC_RANGE
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halt.add_child(label)
	var basis_yaw: Basis = Basis(Vector3.UP, yaw)
	_collider(pos + Vector3(0.0, 2.9, 0.0), Vector3(7.2, 0.25, 2.4), basis_yaw)
	_collider(pos + basis_yaw * Vector3(0.0, 1.45, -0.95), Vector3(6.5, 2.7, 0.12), basis_yaw)


# ---------- Rangkaian tram ----------
func _build_trams(world_seed: int) -> void:
	var car_mesh: ArrayMesh = _make_car_mesh()
	var phase: float = float(posmod(world_seed, 997)) / 997.0
	for i in range(2):
		_trams.append(_make_tram("TramLoop%d" % (i + 1), car_mesh, false, (phase + 0.5 * float(i)) * _loop_length))
	var shuttle_start: float = lerpf(TRAM_HALF_LEN, SHUTTLE_X * 2.0 - TRAM_HALF_LEN, phase)
	_trams.append(_make_tram("TramShuttle", car_mesh, true, shuttle_start))
	for tram: Dictionary in _trams:
		_place_tram(tram)


func _make_tram(tram_name: String, car_mesh: ArrayMesh, is_shuttle: bool, distance: float) -> Dictionary:
	var cars: Array[TramCar] = []
	var lamps: Array[MeshInstance3D] = []
	for i in range(2):
		var car: TramCar = TramCar.new()
		car.name = "%s_Car%d" % [tram_name, i + 1]
		car.collision_layer = 8
		car.collision_mask = 0
		car.sync_to_physics = false
		car.add_to_group("damageable")
		add_child(car)
		var visual: MeshInstance3D = MeshInstance3D.new()
		visual.mesh = car_mesh
		visual.visibility_range_end = TRAM_RANGE
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		car.add_child(visual)
		var shape: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(2.4, 3.0, 7.5)
		shape.shape = box
		shape.position = Vector3(0.0, 1.75, 0.0)
		car.add_child(shape)
		# Sambungan antar gerbong berada di belakang gerbong 1.
		var end_z: float = 3.78 if i == 0 else -3.78
		var lamp: MeshInstance3D = MeshInstance3D.new()
		lamp.mesh = _make_lamp_mesh()
		lamp.position = Vector3(0.0, 0.0, end_z)
		lamp.visibility_range_end = TRAM_RANGE
		lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		car.add_child(lamp)
		cars.append(car)
		lamps.append(lamp)
	var tram: Dictionary = {"cars": cars, "lamps": lamps, "shuttle": is_shuttle, "distance": distance, "direction": 1.0}
	_set_lamps(tram)
	return tram


func _make_car_mesh() -> ArrayMesh:
	# Lokal: y = 0 di permukaan rel, depan = +Z.
	var red: StandardMaterial3D = _mat(Color("#c81e1e"), 0.0, 0.2, 0.4)
	var cream: StandardMaterial3D = _mat(Color(0.82, 0.79, 0.70))
	var window: StandardMaterial3D = _mat(Color(0.14, 0.17, 0.28), 0.12, 0.4, 0.15)
	var dark: StandardMaterial3D = _mat(Color(0.07, 0.07, 0.08))
	var gold: StandardMaterial3D = _mat(Color(0.98, 0.76, 0.12))
	var parts: Dictionary = {red: [], cream: [], window: [], dark: [], gold: []}
	parts[red].append([Vector3(0.0, 1.05, 0.0), Vector3(2.4, 1.3, 7.5)])
	parts[red].append([Vector3(0.0, 2.85, 0.0), Vector3(2.4, 0.3, 7.5)])
	for z: float in [-3.65, -1.85, 0.0, 1.85, 3.65]:
		parts[red].append([Vector3(0.0, 2.2, z), Vector3(2.4, 1.0, 0.2)])
	parts[window].append([Vector3(0.0, 2.2, 0.0), Vector3(2.34, 1.0, 7.44)])
	parts[cream].append([Vector3(0.0, 3.12, 0.0), Vector3(2.2, 0.25, 7.2)])
	parts[cream].append([Vector3(0.0, 1.55, 0.0), Vector3(2.43, 0.1, 7.53)])
	parts[gold].append([Vector3(0.0, 1.22, 0.0), Vector3(2.44, 0.14, 7.52)])
	for z: float in [-0.92, 0.92]:
		parts[dark].append([Vector3(0.0, 1.55, z), Vector3(2.46, 2.1, 0.9)])
		parts[window].append([Vector3(0.0, 2.05, z), Vector3(2.48, 0.85, 0.7)])
	for z: float in [-2.4, 2.4]:
		parts[dark].append([Vector3(0.0, 0.33, z), Vector3(1.9, 0.3, 1.7)])
		for x: float in [-GAUGE_HALF, GAUGE_HALF]:
			for dz: float in [-0.55, 0.55]:
				parts[dark].append([Vector3(x, 0.26, z + dz), Vector3(0.14, 0.45, 0.45)])
	var mesh: ArrayMesh = ArrayMesh.new()
	for material: StandardMaterial3D in parts:
		var st: SurfaceTool = SurfaceTool.new()
		for part: Array in parts[material]:
			var box: BoxMesh = BoxMesh.new()
			box.size = part[1]
			var center: Vector3 = part[0]
			st.append_from(box, 0, Transform3D(Basis(), center))
		st.set_material(material)
		st.commit(mesh)
	# Pantograf: dua lengan miring dan sepatu kontak menyentuh kabel.
	var panto: SurfaceTool = SurfaceTool.new()
	var top: float = WIRE_Y - RAIL_Y
	var knee: Vector3 = Vector3(0.0, 4.25, -0.6)
	_append_beam(panto, Vector3(0.0, 3.24, 0.2), knee, 0.08)
	_append_beam(panto, knee, Vector3(0.0, top - 0.05, 0.0), 0.06)
	_append_beam(panto, Vector3(-0.7, top - 0.04, 0.0), Vector3(0.7, top - 0.04, 0.0), 0.06)
	panto.set_material(dark)
	panto.commit(mesh)
	return mesh


func _append_beam(st: SurfaceTool, a: Vector3, b: Vector3, thickness: float) -> void:
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(thickness, thickness, 1.0)
	st.append_from(box, 0, _segment_transform(a, b, Vector2.ONE))


func _make_lamp_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	for x: float in [-0.75, 0.75]:
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.26, 0.18, 0.06)
		st.append_from(box, 0, Transform3D(Basis(), Vector3(x, 1.0, 0.0)))
	return st.commit()


func _set_lamps(tram: Dictionary) -> void:
	var head: StandardMaterial3D = _mat(Color(1.0, 0.85, 0.3), 2.0)
	var tail: StandardMaterial3D = _mat(Color(0.9, 0.04, 0.02), 1.5)
	var lamps: Array[MeshInstance3D] = tram["lamps"]
	var forward: bool = float(tram["direction"]) > 0.0
	lamps[0].material_override = head if forward else tail
	lamps[1].material_override = tail if forward else head


var _v39_cam: Camera3D
var _rig: Node

func _v39_camera() -> Camera3D:
	if not is_instance_valid(_v39_cam) or not _v39_cam.current:
		_v39_cam = get_viewport().get_camera_3d()
	return _v39_cam

func _physics_process(delta: float) -> void:
	var t0: int = Time.get_ticks_usec()
	_tick(delta)
	var perf: Dictionary = Engine.get_meta("perf_ms", {})
	perf["tram"] = float(Time.get_ticks_usec() - t0) / 1000.0
	Engine.set_meta("perf_ms", perf)

func _tick(delta: float) -> void:
	var cam: Camera3D = _v39_camera()
	var eye: Vector3 = Vector3.ZERO
	var fwd: Vector3 = Vector3.FORWARD
	if cam != null:
		eye = cam.global_position
		fwd = -cam.global_transform.basis.z
		if not is_instance_valid(_rig):
			_rig = get_tree().get_first_node_in_group("camera_rig")
		if is_instance_valid(_rig) and _rig.has_method("get_cam_pos") and _rig.has_method("get_cam_forward"):
			eye = _rig.call("get_cam_pos")
			fwd = _rig.call("get_cam_forward")
	for tram: Dictionary in _trams:
		var distance: float = tram["distance"]
		var direction: float = tram["direction"]
		var is_shuttle: bool = tram["shuttle"]
		var factor: float = 1.0
		if is_shuttle:
			var low: float = TRAM_HALF_LEN
			var high: float = SHUTTLE_X * 2.0 - TRAM_HALF_LEN
			var to_end: float = minf(distance - low, high - distance)
			var to_stop: float = absf(distance - (SHUTTLE_X + 18.0))
			factor = minf(lerpf(0.2, 1.0, smoothstep(0.0, 22.0, to_end)), lerpf(0.35, 1.0, smoothstep(0.0, 22.0, to_stop)))
			distance += SPEED * factor * direction * delta
			if distance >= high or distance <= low:
				distance = clampf(distance, low, high)
				tram["direction"] = -direction
				_set_lamps(tram)
		else:
			for stop: float in _loop_stops:
				var gap: float = absf(fposmod(distance - stop + _loop_length * 0.5, _loop_length) - _loop_length * 0.5)
				factor = minf(factor, lerpf(0.35, 1.0, smoothstep(0.0, 22.0, gap)))
			distance = fposmod(distance + SPEED * factor * delta, _loop_length)
		tram["distance"] = distance
		var culled: bool = false
		if cam != null:
			# posisi logis dari jarak tempuh, bukan posisi node yang mungkin basi
			var at: Vector3 = Vector3(distance - SHUTTLE_X, RAIL_Y, SHUTTLE_Z) if is_shuttle else _sample_loop(float(tram["distance"]))
			var off: Vector3 = to_global(at) - eye
			var d2: float = off.length_squared()
			culled = d2 > TRAM_RANGE * TRAM_RANGE or (d2 > 35.0 * 35.0 and off.dot(fwd) < 0.0)
		if culled != bool(tram.get("culled", false)):
			tram["culled"] = culled
			for car: TramCar in tram["cars"]:
				car.visible = not culled
				car.collision_layer = 0 if culled else 8
		if not culled:
			_place_tram(tram)


func _place_tram(tram: Dictionary) -> void:
	var cars: Array[TramCar] = tram["cars"]
	var distance: float = tram["distance"]
	var is_shuttle: bool = tram["shuttle"]
	for i in range(cars.size()):
		var center: float = distance + CAR_SPACING * (0.5 - float(i))
		if is_shuttle:
			cars[i].transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(center - SHUTTLE_X, RAIL_Y, SHUTTLE_Z))
		else:
			# Dua titik bogie menentukan posisi dan arah gerbong di tikungan.
			var front: Vector3 = _sample_loop(center + 2.4)
			var back: Vector3 = _sample_loop(center - 2.4)
			var dir: Vector3 = (front - back).normalized()
			cars[i].transform = Transform3D(Basis(Vector3.UP, atan2(dir.x, dir.z)), (front + back) * 0.5)


# ---------- Utilitas ----------
func _mat(color: Color, emission: float = 0.0, metallic: float = 0.0, roughness: float = 0.85) -> StandardMaterial3D:
	var key: String = "%s_%.2f_%.2f_%.2f" % [color.to_html(), emission, metallic, roughness]
	if _mats.has(key):
		return _mats[key]
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	if color.a < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if emission > 0.0:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = emission
	_mats[key] = material
	return material


# Kotak satuan diregangkan dari a ke b. size = (lebar, tinggi).
func _segment_transform(a: Vector3, b: Vector3, size: Vector2) -> Transform3D:
	var z: Vector3 = b - a
	var reference: Vector3 = Vector3.RIGHT if absf(z.normalized().y) > 0.99 else Vector3.UP
	var x: Vector3 = reference.cross(z).normalized()
	var y: Vector3 = z.cross(x).normalized()
	return Transform3D(Basis(x * size.x, y * size.y, z), (a + b) * 0.5)


# Dikelompokkan per petak agar visibility_range bekerja sesuai jarak.
func _segment(kind: String, a: Vector3, b: Vector3, size: Vector2, material: StandardMaterial3D) -> void:
	var middle: Vector3 = (a + b) * 0.5
	var cell: Vector2i = Vector2i(floori(middle.x / CHUNK), floori(middle.z / CHUNK))
	var key: String = "%s_%d_%d" % [kind, cell.x, cell.y]
	if not _batches.has(key):
		var origin: Vector3 = Vector3((float(cell.x) + 0.5) * CHUNK, RAIL_Y, (float(cell.y) + 0.5) * CHUNK)
		var list: Array[Transform3D] = []
		_batches[key] = {"origin": origin, "material": material, "list": list}
	var xform: Transform3D = _segment_transform(a, b, size)
	xform.origin -= _batches[key]["origin"]
	_batches[key]["list"].append(xform)


func _commit_batches() -> void:
	for key: String in _batches:
		var batch: Dictionary = _batches[key]
		var list: Array[Transform3D] = batch["list"]
		var box: BoxMesh = BoxMesh.new()
		box.material = batch["material"]
		var multimesh: MultiMesh = MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = box
		multimesh.instance_count = list.size()
		for i in range(list.size()):
			multimesh.set_instance_transform(i, list[i])
		var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
		instance.name = key
		instance.multimesh = multimesh
		instance.position = batch["origin"]
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.visibility_range_end = STATIC_RANGE
		add_child(instance)
	_batches.clear()


func _box(parent: Node3D, pos: Vector3, size: Vector3, material: StandardMaterial3D) -> void:
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	box.material = material
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = box
	instance.position = pos
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.visibility_range_end = STATIC_RANGE
	parent.add_child(instance)


func _collider(pos: Vector3, size: Vector3, basis_in: Basis = Basis()) -> void:
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.transform = Transform3D(basis_in, pos)
	_static_body.add_child(shape)
