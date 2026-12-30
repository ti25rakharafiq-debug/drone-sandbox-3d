class_name TrafficManager
extends Node3D

const Vehicle = preload("res://scripts/entities/vehicle_actor.gd")
const Roads = preload("res://scripts/visuals/v6_05_roads.gd") # V6_05
const FALLBACK := [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const RING_MIN := 45.0
const RING_MAX := 130.0
const RING_DESPAWN := 170.0
const STREAM_INTERVAL := 0.5
const MOVES_PER_STREAM := 6
const SAMPLE_STEP := 25.0

@export var car_count := 18
@export var motorcycle_count := 14
@export var bus_count := 4
@export var military_truck_count := 2
@export var military_jeep_count := 2
## Bagian dari car_count yang diprioritaskan di jalan penghubung.
@export var highway_car_count := 8

var _vehicles: Array = []
var _civilians: Array = []
var _prefers_highway: Dictionary = {}
var _loops: Array = []
var _samples: Array = []
var _xs: Array = []
var _zs: Array = []
var _drone_cache := Vehicle.DroneCache.new()
var _stream_t := 0.0
var _primed := false

func _init() -> void:
	add_to_group("traffic_manager")

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for v in _vehicles:
		v.queue_free()
	_vehicles.clear()
	_civilians.clear()
	_prefers_highway.clear()
	_primed = false
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var xs: Array = []
	var zs: Array = []
	for c in world_data.get("road_grid_coords", []):
		if c is Vector2 or c is Vector2i:
			_add_unique(xs, float(c.x))
			_add_unique(zs, float(c.y))
		elif c is Vector3 or c is Vector3i:
			_add_unique(xs, float(c.x))
			_add_unique(zs, float(c.z))
		else:
			_add_unique(xs, float(c))
			_add_unique(zs, float(c))
	if xs.size() < 2 or zs.size() < 2:
		xs = FALLBACK.duplicate()
		zs = FALLBACK.duplicate()
	xs.sort()
	zs.sort()
	_xs = xs
	_zs = zs
	var routes := _highway_routes()
	_build_samples(routes)
	for i in car_count + motorcycle_count + bus_count:
		var type := "bus"
		var on_highway := true
		if i < car_count:
			type = "truck" if i % 9 == 4 else ("van" if i % 6 == 2 else ("suv" if i % 4 == 1 else "car"))
			on_highway = i < highway_car_count
		elif i < car_count + motorcycle_count:
			type = "motorcycle"
			on_highway = i % 4 == 0
		var v := _spawn(type, h)
		v.respawn_hook = _on_vehicle_respawned
		_civilians.append(v)
		_prefers_highway[v] = on_highway
		if on_highway and not _loops.is_empty():
			v.assign_loop(_loops[i % _loops.size()])
			v.respawn()
	_setup_military(world_data, routes, h)
	call_deferred("_v605_roads", world_data.get("sidewalk_segments", []), h)

# Setengah lebar jalan kota ditaksir dari jarak trotoar ke garis grid terdekat.
func _v605_roads(sidewalks: Array, h: Callable) -> void:
	var root := get_parent()
	if root == null:
		return
	var gaps: Array[float] = []
	for seg: Variant in sidewalks:
		if not (seg is Array) or seg.size() < 2:
			continue
		var a: Vector3 = Vector3(seg[0].x, 0, seg[0].y) if seg[0] is Vector2 else (seg[0] if seg[0] is Vector3 else Vector3.INF)
		var b: Vector3 = Vector3(seg[1].x, 0, seg[1].y) if seg[1] is Vector2 else (seg[1] if seg[1] is Vector3 else Vector3.INF)
		if not (a.is_finite() and b.is_finite()):
			continue
		var along_x: bool = absf(b.x - a.x) > absf(b.z - a.z)
		var coord: float = a.z if along_x else a.x
		var best := INF
		for line: float in (_zs if along_x else _xs):
			best = minf(best, absf(coord - line))
		if best > 4.0 and best < 16.0:
			gaps.append(best)
	if not gaps.is_empty():
		gaps.sort()
		root.set_meta(Roads.META_HALF, clampf(gaps[int(gaps.size() / 2.0)] - 1.5, 5.0, 10.0))
	else:
		push_warning("[V6_05] trotoar tidak terbaca: detail jalan kota dilewati")
	Roads.apply(root, h)

func _spawn(type: String, h: Callable) -> Vehicle:
	var v := Vehicle.new()
	add_child(v)
	v.set_physics_process(false)
	v.neighbors = _vehicles
	v.drone_provider = get_drone
	v.configure(type, _xs, _zs, h)
	_vehicles.append(v)
	return v

# --------------------------------------------------------------- militer ---
func _setup_military(world_data: Dictionary, routes: Array, h: Callable) -> void:
	var base: Rect2 = Rect2(510, 272, 612, 612)
	var layout_base: Variant = Vehicle.layout_const("MILITARY_RECT", base)
	if layout_base is Rect2:
		base = layout_base.abs()
	if world_data.get("military_bounds") is Rect2:
		base = world_data["military_bounds"].abs()
	var center := base.get_center()
	var gate := Vector2(base.position.x, center.y)
	var layout_gate: Variant = Vehicle.layout_const("MILITARY_GATE", gate)
	if layout_gate is Vector2:
		gate = layout_gate

	# patroli keliling: truk di ring luar, jip di ring dalam berlawanan arah
	var outer := _rect_loop(base.grow(-12.0))
	var inner := _rect_loop(base.grow(-19.0))
	inner.reverse()
	for i in military_truck_count:
		var truck := _spawn("mil_truck", h)
		truck.set_cruise(7.5)
		truck.assign_loop(outer)
		_place_along(truck, outer, _loop_length(outer) * float(i) / float(military_truck_count))
	for i in military_jeep_count:
		var jeep := _spawn("mil_jeep", h)
		jeep.set_cruise(9.5)
		jeep.assign_loop(inner)
		_place_along(jeep, inner, _loop_length(inner) * float(i) / float(military_jeep_count))

	# konvoi di ujung jalan raya militer, keluar-masuk lewat gerbang
	var convoy_road: Array = []
	for route: Array in routes:
		var last: Vector3 = route[route.size() - 1]
		if base.grow(10.0).has_point(Vector2(last.x, last.z)):
			convoy_road = route.slice(maxi(0, route.size() - 3))
			break
	if convoy_road.is_empty():
		convoy_road = [Vector3(gate.x, 0, gate.y), Vector3(center.x, 0, center.y)]
	var convoy := Vehicle.make_lane_loop(convoy_road)
	if convoy.size() >= 2:
		var order: Array[String] = ["mil_jeep", "mil_truck", "mil_truck", "mil_jeep"]
		for i in order.size():
			var unit := _spawn(order[i], h)
			unit.set_cruise(7.0)
			unit.assign_loop(convoy)
			_place_along(unit, convoy, 60.0 - 14.0 * float(i))

	# kendaraan parkir berjajar di kiri-kanan jalan dalam gerbang
	var inward := (center - gate).normalized()
	if inward.length_squared() < 0.5:
		inward = Vector2.RIGHT
	var side := Vector2(-inward.y, inward.x)
	for k in 3:
		for s: float in [-1.0, 1.0]:
			var at := gate + inward * (48.0 + 11.0 * float(k)) + side * s * 16.0
			var face := -side * s
			var parked := _spawn("mil_truck" if s < 0.0 else "mil_jeep", h)
			parked.set_parked(Vector3(at.x, 0, at.y), atan2(-face.x, -face.y))

func _rect_loop(r: Rect2) -> Array[Vector3]:
	var out: Array[Vector3] = [
		Vector3(r.position.x, 0, r.position.y), Vector3(r.end.x, 0, r.position.y),
		Vector3(r.end.x, 0, r.end.y), Vector3(r.position.x, 0, r.end.y),
	]
	return out

func _loop_length(loop: Array) -> float:
	var total := 0.0
	for i in loop.size():
		var a: Vector3 = loop[i]
		var b: Vector3 = loop[(i + 1) % loop.size()]
		total += a.distance_to(b)
	return total

func _place_along(v: Vehicle, loop: Array, distance: float) -> void:
	var total := _loop_length(loop)
	if total <= 0.0:
		return
	var left := fposmod(distance, total)
	for i in loop.size():
		var a: Vector3 = loop[i]
		var b: Vector3 = loop[(i + 1) % loop.size()]
		var length := a.distance_to(b)
		if left <= length and length > 0.0:
			v.place_on_route(i + 1, left / length)
			return
		left -= length

# ------------------------------------------------------------- streaming ---
func _build_samples(routes: Array) -> void:
	_loops.clear()
	_samples.clear()
	for route: Array in routes:
		var loop := Vehicle.make_lane_loop(route)
		if loop.size() < 2:
			continue
		var loop_id := _loops.size()
		_loops.append(loop)
		for i in loop.size():
			var a: Vector3 = loop[posmod(i - 1, loop.size())]
			var b: Vector3 = loop[i]
			var count := maxi(1, ceili(a.distance_to(b) / SAMPLE_STEP))
			for k in count:
				var t := (float(k) + 0.5) / float(count)
				_samples.append({"loop": loop_id, "i": i, "t": t, "p": a.lerp(b, t)})

func _focus() -> Vector3:
	var drone := get_drone()
	if drone != null:
		return drone.global_position
	var cam := _v39_camera()
	return cam.global_position if cam != null else Vector3.ZERO

func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Titik aman untuk dipindahi: masih dalam ring, tak terlihat muncul, dan kosong.
func _spot_ok(v: Vehicle, at: Vector3, focus: Vector3, allow_visible: bool) -> bool:
	var dist := _flat_distance(at, focus)
	if dist > RING_MAX or dist < (25.0 if allow_visible else RING_MIN):
		return false
	if not allow_visible and _fwd != Vector3.ZERO:
		var rel := Vector3(at.x, 2.0, at.z) - _eye
		var seen_dist := rel.length()
		if seen_dist < 100.0 and rel.dot(_fwd) > -0.2 * seen_dist:
			return false
	for o in _vehicles:
		if o != v and _flat_distance(o.position, at) < 10.0:
			return false
	return true

func _try_highway(v: Vehicle, focus: Vector3, allow_visible: bool) -> bool:
	if _samples.is_empty():
		return false
	for _n in 24:
		var sample: Dictionary = _samples[randi() % _samples.size()]
		if _spot_ok(v, sample["p"], focus, allow_visible):
			v.assign_loop(_loops[sample["loop"]])
			v.place_on_route(sample["i"], sample["t"])
			return true
	return false

func _try_grid(v: Vehicle, focus: Vector3, allow_visible: bool) -> bool:
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for _n in 24:
		var start := Vector2i(randi() % _xs.size(), randi() % _zs.size())
		var d: Vector2i = dirs[randi() % dirs.size()]
		var next := start + d
		if next.x < 0 or next.y < 0 or next.x >= _xs.size() or next.y >= _zs.size():
			continue
		var t := randf_range(0.1, 0.85)
		var a := Vector3(_xs[start.x], 0, _zs[start.y])
		var b := Vector3(_xs[next.x], 0, _zs[next.y])
		if _spot_ok(v, a.lerp(b, t), focus, allow_visible):
			v.place_on_grid(start, d, t)
			return true
	return false

func _relocate(v: Vehicle, focus: Vector3, allow_visible: bool) -> bool:
	if _prefers_highway.get(v, false):
		return _try_highway(v, focus, allow_visible) or _try_grid(v, focus, allow_visible)
	return _try_grid(v, focus, allow_visible) or _try_highway(v, focus, allow_visible)

func _on_vehicle_respawned(v: Vehicle) -> void:
	_relocate(v, _focus(), false)

var _v39_cam: Camera3D
var _rig: Node
var _eye := Vector3.ZERO
var _fwd := Vector3.ZERO

func _v39_camera() -> Camera3D:
	if not is_instance_valid(_v39_cam) or not _v39_cam.current:
		_v39_cam = get_viewport().get_camera_3d()
	return _v39_cam

var _rr := 0

func step_traffic(dt: float, cam_pos: Vector3, cam_fwd: Vector3, _in_cone: float = 0.25) -> void:
	var count := _vehicles.size()
	var budget := 4
	var next_rr := _rr
	for k in count:
		var i := (_rr + k) % count
		var v: Vehicle = _vehicles[i]
		if v.is_destroyed:
			v.visible = true
			v.tm_detail(true)
			var asleep := v.tm_can_sleep()
			if v.is_physics_processing() == asleep:
				v.set_physics_process(not asleep)
				v.tm_acc = 0.0
			if asleep:
				v.tm_acc += dt
				if v.tm_acc >= 0.5:
					var wreck_step: float = v.tm_acc
					v.tm_acc = 0.0
					v.tm_wreck(wreck_step)
			continue
		if v.is_physics_processing():
			v.set_physics_process(false)
		var off := v.global_position - cam_pos
		var dist := off.length() if cam_fwd != Vector3.ZERO else 0.0
		var dot := off.dot(cam_fwd) / dist if dist > 0.01 else 1.0
		if dist > 135.0 or (dist > 30.0 and dot < 0.0):
			v.visible = false
			v.tm_acc = minf(v.tm_acc + dt, 3.0)
			continue
		v.visible = true
		var active := dist <= 60.0 and dot >= 0.42
		v.tm_detail(active)
		v.tm_acc = maxf(v.tm_acc, minf(v.tm_acc + dt, 0.5))
		if active:
			if v.tm_acc > 0.5:
				v.tm_glide(v.tm_acc)
			else:
				v.tm_step(v.tm_acc, true, false)
			v.tm_acc = 0.0
		elif budget > 0:
			budget -= 1
			next_rr = (i + 1) % count
			v.tm_glide(v.tm_acc)
			v.tm_acc = 0.0
	_rr = next_rr

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_v40_tick(delta)
	VehicleActor.perf_ms("traffic", t0)

func _v40_tick(delta: float) -> void:
	var cam := _v39_camera()
	if not is_instance_valid(_rig):
		_rig = get_tree().get_first_node_in_group("camera_rig")
	_eye = Vector3.ZERO
	_fwd = Vector3.ZERO
	if cam != null:
		_eye = cam.global_position
		_fwd = -cam.global_transform.basis.z
		if is_instance_valid(_rig):
			if _rig.has_method("get_cam_pos"):
				_eye = _rig.call("get_cam_pos")
			if _rig.has_method("get_cam_forward"):
				_fwd = _rig.call("get_cam_forward")
	step_traffic(delta, _eye, _fwd)
	_stream_t -= delta
	if _stream_t > 0.0 or _civilians.is_empty():
		return
	_stream_t = STREAM_INTERVAL
	var focus := _focus()
	if not _primed:
		_primed = true
		for v: Vehicle in _civilians:
			_relocate(v, focus, true)
		return
	var moved := 0
	for v: Vehicle in _civilians:
		if v.is_destroyed or _flat_distance(v.position, focus) <= RING_DESPAWN:
			continue
		_relocate(v, focus, false)
		moved += 1
		if moved >= MOVES_PER_STREAM:
			break

# ------------------------------------------------------------------ data ---
## Jalan penghubung dari BiomeLayout.get_highways(); format titik dibuat lentur.
func _highway_routes() -> Array:
	var out: Array = []
	var script := Vehicle.opt_script(Vehicle.LAYOUT_PATH)
	if not Vehicle.has_static(script, "get_highways"):
		return out
	var raw: Variant = script.call("get_highways")
	if not raw is Array:
		return out
	for road: Variant in raw:
		var points: Variant = road
		if road is Dictionary:
			points = road.get("points", [])
			if points.is_empty():
				points = [road.get("start", road.get("from", road.get("a"))), road.get("end", road.get("to", road.get("b")))]
		if not (points is Array or points is PackedVector2Array or points is PackedVector3Array):
			continue
		var route: Array = []
		for p: Variant in points:
			var v: Variant = null
			if p is Vector2 or p is Vector2i:
				v = Vector3(p.x, 0, p.y)
			elif p is Vector3 or p is Vector3i:
				v = Vector3(p.x, 0, p.z)
			if v != null and (route.is_empty() or route.back().distance_to(v) > 2.0):
				route.append(v)
		if route.size() >= 2:
			out.append(route)
	return out

## Referensi drone bersama untuk semua kendaraan (dicari ulang tiap 0.5 detik).
func get_drone() -> Node3D:
	return _drone_cache.fetch(self)

func _add_unique(list: Array, value: float) -> void:
	if not list.has(value):
		list.append(value)

func get_active_vehicles() -> Array:
	return _vehicles.filter(func(v): return not v.is_destroyed)

func reset_all() -> void:
	for v in _vehicles:
		v.respawn()
	_primed = false
