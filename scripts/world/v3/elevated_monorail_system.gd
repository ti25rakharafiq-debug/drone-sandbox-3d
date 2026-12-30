class_name ElevatedMonorailSystem
extends Node3D
## Monorel layang ala Chongqing (Liziba): loop, tiang, 3 gedung bolong, 2 rangkaian kereta.

const GROUND_Y: float = 2.0
const MONORAIL_Y: float = 22.0
const LOOP_HALF: float = 120.0
const FILLET: float = 28.0
const ARC_STEPS: int = 12
const CITY_ROADS: Array[float] = [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const ROAD_CLEAR: float = 9.0
const PILLAR_SPACING: float = 32.0
const TUNNEL_BOTTOM: float = 20.5
const TUNNEL_W: float = 14.0
const TUNNEL_H: float = 11.0
const HOLLOW_SITES: Array[Dictionary] = [
	{"pos": Vector3(-40.0, 2.0, -120.0), "axis": "x", "size": Vector3(34.0, 44.0, 28.0)},
	{"pos": Vector3(120.0, 2.0, 40.0), "axis": "z", "size": Vector3(28.0, 48.0, 34.0)},
	{"pos": Vector3(-40.0, 2.0, 120.0), "axis": "x", "size": Vector3(34.0, 46.0, 28.0)}
]
const TRAIN_SPEED: float = 14.0
const CAR_LENGTH: float = 8.0
const CAR_SPACING: float = 8.8
const CARS_PER_TRAIN: int = 4
const BOGIE_HALF: float = 2.8
const BUILD_RANGE: float = 200.0
const TRAIN_RANGE: float = 170.0
const CHUNK_SIZE: float = 80.0
const V607 := preload("res://scripts/visuals/v6_07_transit.gd")


class MonoCar extends AnimatableBody3D:
	## Kereta kebal: tetap menyediakan kontrak damage layer 8.
	func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
		return {"hit": true, "destroyed": false, "points": 0, "damage": 0.0}

	func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
		return 0


var _path: PackedVector2Array = PackedVector2Array()
var _cum: PackedFloat32Array = PackedFloat32Array()
var _total: float = 0.0
var _head: float = 0.0
var _cars: Array[MonoCar] = []
var _car_offsets: PackedFloat32Array = PackedFloat32Array()
var _mats: Dictionary = {}
var _unit_box: BoxMesh
var _batches: Dictionary = {}
var _ground: Object
var _ground_seed: int = 20261226
var _feet: PackedVector3Array = PackedVector3Array()


func build(_world_seed: int, _terrain: Object) -> Node3D:
	name = "ElevatedMonorailSystem"
	_ground = _terrain
	_ground_seed = _world_seed
	_feet = PackedVector3Array()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_cars.clear()
	_car_offsets = PackedFloat32Array()
	_head = 0.0
	_unit_box = BoxMesh.new()
	_unit_box.size = Vector3.ONE
	_batches.clear()
	_make_path()
	_build_viaduct()
	_build_pillars()
	for i: int in range(HOLLOW_SITES.size()):
		_build_hollow_building(i)
	_build_trains()
	_commit_batches()
	_place_cars()
	set_meta("v6_07_feet", _feet)
	set_meta("v6_07_ao_size", 3.8)
	V607.decorate(self, _ground, _ground_seed)
	return self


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
	perf["mono"] = float(Time.get_ticks_usec() - t0) / 1000.0
	Engine.set_meta("perf_ms", perf)

func _tick(delta: float) -> void:
	if _total <= 0.0:
		return
	_head = fposmod(_head + TRAIN_SPEED * delta, _total)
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
	for i: int in range(_cars.size()):
		var car: MonoCar = _cars[i]
		var culled: bool = false
		if cam != null:
			var off: Vector3 = to_global(_sample(_head + _car_offsets[i])) - eye
			var d2: float = off.length_squared()
			culled = d2 > TRAIN_RANGE * TRAIN_RANGE or (d2 > 35.0 * 35.0 and off.dot(fwd) < 0.0)
		if car.visible == culled:
			car.visible = not culled
			car.collision_layer = 0 if culled else 8
		if not culled:
			_place_car(i)


# ---------- Jalur ----------

func _make_path() -> void:
	_path = PackedVector2Array()
	var c: float = LOOP_HALF - FILLET
	_path.append(Vector2(-c, -LOOP_HALF))
	_path.append(Vector2(c, -LOOP_HALF))
	_add_arc(Vector2(c, -c), -PI * 0.5)
	_path.append(Vector2(LOOP_HALF, c))
	_add_arc(Vector2(c, c), 0.0)
	_path.append(Vector2(-c, LOOP_HALF))
	_add_arc(Vector2(-c, c), PI * 0.5)
	_path.append(Vector2(-LOOP_HALF, -c))
	_add_arc(Vector2(-c, -c), PI)
	_cum = PackedFloat32Array()
	_cum.append(0.0)
	_total = 0.0
	for i: int in range(1, _path.size()):
		_total += _path[i - 1].distance_to(_path[i])
		_cum.append(_total)


func _add_arc(center: Vector2, start: float) -> void:
	for k: int in range(1, ARC_STEPS + 1):
		var a: float = start + PI * 0.5 * float(k) / float(ARC_STEPS)
		_path.append(center + Vector2(cos(a), sin(a)) * FILLET)


func _sample(s: float) -> Vector3:
	var d: float = fposmod(s, _total)
	var i: int = clampi(_cum.bsearch(d, false) - 1, 0, _path.size() - 2)
	var span: float = maxf(_cum[i + 1] - _cum[i], 0.001)
	var p: Vector2 = _path[i].lerp(_path[i + 1], clampf((d - _cum[i]) / span, 0.0, 1.0))
	return Vector3(p.x, MONORAIL_Y, p.y)


func _heading(forward: Vector3) -> Basis:
	var f: Vector3 = forward.normalized()
	return Basis(Vector3.UP.cross(f), Vector3.UP, f)


# ---------- Helper ----------

func _mat(key: String, color: Color, rough: float = 0.8, metal: float = 0.0, glow: float = 0.0) -> StandardMaterial3D:
	if _mats.has(key):
		var cached: StandardMaterial3D = _mats[key]
		return cached
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = glow
	_mats[key] = m
	return m


func _box(parent: Node3D, box_size: Vector3, pos: Vector3, mat: Material, rot: Basis = Basis.IDENTITY, far: float = BUILD_RANGE, shadow: bool = false) -> void:
	# Hanya dicatat; _commit_batches() menggabungkannya per induk/material/chunk.
	var cell: Vector3i = Vector3i((pos / CHUNK_SIZE).floor())
	cell.y = 0
	if parent is MonoCar:
		cell = Vector3i.ZERO
	var key: Array = [parent.get_instance_id(), mat.get_instance_id(), far, shadow, cell]
	if not _batches.has(key):
		_batches[key] = {"parent": parent, "mat": mat, "far": far, "shadow": shadow, "xf": []}
	_batches[key]["xf"].append(Transform3D(Basis(rot.x * box_size.x, rot.y * box_size.y, rot.z * box_size.z), pos))


func _commit_batches() -> void:
	for batch: Dictionary in _batches.values():
		var list: Array = batch["xf"]
		var center: Vector3 = Vector3.ZERO
		for xf: Transform3D in list:
			center += xf.origin
		center /= float(list.size())
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _unit_box
		mm.instance_count = list.size()
		for i: int in range(list.size()):
			var xf: Transform3D = list[i]
			xf.origin -= center
			mm.set_instance_transform(i, xf)
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = batch["mat"]
		mmi.position = center
		# jarak diukur ke pusat chunk
		mmi.visibility_range_end = minf(float(batch["far"]), BUILD_RANGE)
		if not batch["shadow"]:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var parent: Node3D = batch["parent"]
		parent.add_child(mmi)
	_batches.clear()


func _collider(body: CollisionObject3D, box_size: Vector3, pos: Vector3, rot: Basis = Basis.IDENTITY) -> void:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = box_size
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = shape
	cs.transform = Transform3D(rot, pos)
	body.add_child(cs)


func _static_body(parent: Node3D, body_name: String) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = body_name
	body.collision_layer = 1
	body.collision_mask = 0
	parent.add_child(body)
	return body


# ---------- Viaduct & tiang ----------

func _build_viaduct() -> void:
	var body: StaticBody3D = _static_body(self, "Viaduct")
	var concrete: StandardMaterial3D = V607.concrete_material(Color(0.66, 0.66, 0.64))
	var rail: StandardMaterial3D = _mat("rail", Color(0.35, 0.38, 0.42), 0.5, 0.5)
	for i: int in range(_path.size() - 1):
		var a: Vector3 = Vector3(_path[i].x, MONORAIL_Y, _path[i].y)
		var b: Vector3 = Vector3(_path[i + 1].x, MONORAIL_Y, _path[i + 1].y)
		var length: float = a.distance_to(b) + 0.15
		var rot: Basis = _heading(b - a)
		var mid: Vector3 = (a + b) * 0.5
		var beam_pos: Vector3 = mid + Vector3(0.0, -0.7, 0.0)
		_collider(body, Vector3(2.4, 1.4, length), beam_pos, rot)
		# Visual dipecah <= 24 m agar balok jauh benar-benar ter-cull
		var pieces: int = maxi(1, ceili(length / 24.0))
		var piece_len: float = length / float(pieces)
		for k: int in range(pieces):
			var shift: Vector3 = rot.z * (piece_len * (float(k) + 0.5) - length * 0.5)
			_box(body, Vector3(2.4, 0.45, piece_len), mid + shift + Vector3(0.0, -0.225, 0.0), concrete, rot)
			_box(body, Vector3(1.2, 0.95, piece_len), mid + shift + Vector3(0.0, -0.925, 0.0), concrete, rot)
			for edge: float in [-1.19, 1.19]:
				_box(body, Vector3(0.08, 0.4, piece_len), mid + shift + rot.x * edge + Vector3(0.0, -0.15, 0.0), concrete, rot)
			if length > 6.0:
				var joint: Vector3 = mid + rot.z * (piece_len * float(k) - length * 0.5 + 0.1) + Vector3(0.0, -0.225, 0.0)
				_box(body, Vector3(2.46, 0.47, 0.09), joint, _mat("joint", Color(0.12, 0.12, 0.12), 0.9), rot)
			for side: float in [-1.15, 1.15]:
				_box(body, Vector3(0.1, 0.35, piece_len), mid + shift + rot.x * side + Vector3(0.0, 0.17, 0.0), rail, rot)


func _inside_building(p: Vector3, margin: float) -> bool:
	for site: Dictionary in HOLLOW_SITES:
		var pos: Vector3 = site["pos"]
		var dim: Vector3 = site["size"]
		if absf(p.x - pos.x) <= dim.x * 0.5 + margin and absf(p.z - pos.z) <= dim.z * 0.5 + margin:
			return true
	return false


func _near_road(p: Vector3) -> bool:
	for road: float in CITY_ROADS:
		if absf(p.x - road) < ROAD_CLEAR or absf(p.z - road) < ROAD_CLEAR:
			return true
	return false


func _build_pillars() -> void:
	var body: StaticBody3D = _static_body(self, "Pillars")
	var concrete: StandardMaterial3D = V607.concrete_material(Color(0.58, 0.58, 0.56))
	var count: int = maxi(1, roundi(_total / PILLAR_SPACING))
	var step: float = _total / float(count)
	var shifts: Array[float] = [0.0, 2.0, -2.0, 4.0, -4.0, 6.0, -6.0, 8.0, -8.0, 10.0, -10.0, 12.0, -12.0, 14.0, -14.0]
	for i: int in range(count):
		var base_s: float = (float(i) + 0.5) * step
		for shift: float in shifts:
			var s: float = base_s + shift
			var p: Vector3 = _sample(s)
			if _near_road(p):
				continue
			if not _inside_building(p, 2.0):
				_add_pillar(body, p, _heading(_sample(s + 1.0) - _sample(s - 1.0)), concrete)
			break


func _add_pillar(body: StaticBody3D, p: Vector3, rot: Basis, mat: Material) -> void:
	var top: float = 18.6
	var foot: float = V607.foot_y(_ground, _ground_seed, p.x, p.z, 0.7, GROUND_Y)
	var height: float = maxf(top - foot, 1.0)
	var column_pos: Vector3 = Vector3(p.x, top - height * 0.5, p.z)
	var surface: float = foot + V607.FOOT_SINK
	_box(body, Vector3(2.1, 0.7, 2.1), Vector3(p.x, surface + 0.05, p.z), _mat("footing", Color(0.24, 0.24, 0.24), 0.95), rot)
	_feet.append(Vector3(p.x, surface, p.z))
	_box(body, Vector3(1.4, height, 1.4), column_pos, mat, rot)
	_collider(body, Vector3(1.4, height, 1.4), column_pos, rot)
	var cap_pos: Vector3 = Vector3(p.x, 20.15, p.z)
	_box(body, Vector3(3.4, 0.9, 1.8), cap_pos, mat, rot)
	_collider(body, Vector3(3.4, 0.9, 1.8), cap_pos, rot)
	for side: float in [-1.0, 1.0]:
		var arm_rot: Basis = rot * Basis(Vector3(0.0, 0.0, 1.0), -side * 0.6)
		_box(body, Vector3(0.6, 2.4, 1.2), Vector3(p.x, 18.9, p.z) + rot.x * side * 0.8, mat, arm_rot)


# ---------- Gedung bolong ----------

func _build_hollow_building(index: int) -> void:
	var site: Dictionary = HOLLOW_SITES[index]
	var pos: Vector3 = site["pos"]
	var dim: Vector3 = site["size"]
	var axis: String = site["axis"]
	var along: Vector3 = Vector3.RIGHT if axis == "x" else Vector3.BACK
	var cross: Vector3 = Vector3.BACK if axis == "x" else Vector3.RIGHT
	var length: float = dim.x if axis == "x" else dim.z
	var width: float = dim.z if axis == "x" else dim.x
	var roof: float = pos.y + dim.y
	var tunnel_top: float = TUNNEL_BOTTOM + TUNNEL_H
	var side_w: float = (width - TUNNEL_W) * 0.5
	var side_c: float = TUNNEL_W * 0.5 + side_w * 0.5
	var flat: Vector3 = Vector3(pos.x, 0.0, pos.z)

	var holder: Node3D = Node3D.new()
	holder.name = "HollowBuilding%d" % (index + 1)
	add_child(holder)
	var white: StandardMaterial3D = _mat("white", Color(0.84, 0.85, 0.86), 0.75)

	# Empat StaticBody3D terpisah supaya terowongan benar-benar tembus.
	_wall(holder, "Podium", Vector3(dim.x, TUNNEL_BOTTOM - pos.y, dim.z), flat + Vector3(0.0, (pos.y + TUNNEL_BOTTOM) * 0.5, 0.0), white)
	var side_size: Vector3 = Vector3(length, TUNNEL_H, side_w) if axis == "x" else Vector3(side_w, TUNNEL_H, length)
	var mid_y: float = TUNNEL_BOTTOM + TUNNEL_H * 0.5
	_wall(holder, "SideLeft", side_size, flat - cross * side_c + Vector3(0.0, mid_y, 0.0), white)
	_wall(holder, "SideRight", side_size, flat + cross * side_c + Vector3(0.0, mid_y, 0.0), white)
	_wall(holder, "Tower", Vector3(dim.x, roof - tunnel_top, dim.z), flat + Vector3(0.0, (tunnel_top + roof) * 0.5, 0.0), white)

	_build_windows(holder, flat, along, cross, length, width, pos.y, roof)
	_build_portals(holder, flat, along, cross, length)
	_build_tunnel_glow(holder, flat, along, cross, length)
	_box(holder, Vector3(dim.x * 0.6, 1.6, dim.z * 0.6), flat + Vector3(0.0, roof + 0.8, 0.0), _mat("roof", Color(0.3, 0.36, 0.44), 0.6))
	if index == 0:
		_build_station(holder, flat, along, cross, length)


func _wall(parent: Node3D, wall_name: String, wall_size: Vector3, pos: Vector3, mat: Material) -> void:
	var body: StaticBody3D = _static_body(parent, wall_name)
	body.position = pos
	_box(parent, wall_size, pos, mat, Basis.IDENTITY, BUILD_RANGE, false)
	_collider(body, wall_size, Vector3.ZERO)


func _build_windows(parent: Node3D, flat: Vector3, along: Vector3, cross: Vector3, length: float, width: float, base_y: float, roof: float) -> void:
	var xforms: Array[Transform3D] = []
	var faces: Array[Vector3] = [along, -along, cross, -cross]
	for normal: Vector3 in faces:
		var is_end: bool = absf(normal.dot(along)) > 0.5
		var face_w: float = width if is_end else length
		var depth: float = length * 0.5 if is_end else width * 0.5
		var tangent: Vector3 = Vector3.UP.cross(normal)
		var cols: int = int((face_w - 2.0) / 3.2)
		var y: float = base_y + 3.0
		while y < roof - 1.5:
			for col: int in range(cols):
				var u: float = (float(col) - float(cols - 1) * 0.5) * 3.2
				if is_end and absf(u) < 9.0 and y > TUNNEL_BOTTOM - 2.0 and y < TUNNEL_BOTTOM + TUNNEL_H + 2.0:
					continue
				var origin: Vector3 = flat + normal * (depth + 0.04) + tangent * u + Vector3(0.0, y, 0.0)
				xforms.append(Transform3D(Basis(tangent * 2.6, Vector3.UP * 2.3, normal * 0.08), origin))
			y += 3.5
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _unit_box
	mm.instance_count = xforms.size()
	for i: int in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.name = "Windows"
	mmi.multimesh = mm
	mmi.material_override = _mat("glass", Color(0.26, 0.42, 0.55), 0.15, 0.6)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = BUILD_RANGE
	parent.add_child(mmi)


func _build_portals(parent: Node3D, flat: Vector3, along: Vector3, cross: Vector3, length: float) -> void:
	var accent: StandardMaterial3D = _mat("accent", Color(0.92, 0.36, 0.12), 0.5, 0.1, 0.25)
	var rot: Basis = Basis(cross, Vector3.UP, along)
	var mid_y: float = TUNNEL_BOTTOM + TUNNEL_H * 0.5
	for end: float in [-1.0, 1.0]:
		var mouth: Vector3 = flat + along * end * (length * 0.5 + 0.2)
		for side: float in [-1.0, 1.0]:
			_box(parent, Vector3(0.7, TUNNEL_H + 1.4, 0.5), mouth + cross * side * (TUNNEL_W * 0.5 + 0.35) + Vector3(0.0, mid_y, 0.0), accent, rot)
		for y: float in [TUNNEL_BOTTOM - 0.35, TUNNEL_BOTTOM + TUNNEL_H + 0.35]:
			_box(parent, Vector3(TUNNEL_W + 1.4, 0.7, 0.5), mouth + Vector3(0.0, y, 0.0), accent, rot)


func _build_tunnel_glow(parent: Node3D, flat: Vector3, along: Vector3, cross: Vector3, length: float) -> void:
	var glow_root: Node3D = Node3D.new()
	glow_root.name = "TunnelGlow"
	parent.add_child(glow_root)
	var warm: StandardMaterial3D = _mat("glow", Color(1.0, 0.86, 0.62), 0.5, 0.0, 1.6)
	var rot: Basis = Basis(cross, Vector3.UP, along)
	for side: float in [-3.5, 3.5]:
		_box(glow_root, Vector3(0.35, 0.12, length - 1.0), flat + cross * side + Vector3(0.0, TUNNEL_BOTTOM + TUNNEL_H - 0.08, 0.0), warm, rot, 500.0)


func _build_station(parent: Node3D, flat: Vector3, along: Vector3, cross: Vector3, length: float) -> void:
	var body: StaticBody3D = _static_body(parent, "StationPlatform")
	var rot: Basis = Basis(cross, Vector3.UP, along)
	var deck: StandardMaterial3D = _mat("deck", Color(0.45, 0.47, 0.5), 0.85)
	var yellow: StandardMaterial3D = _mat("yellow", Color(0.98, 0.8, 0.1), 0.7)
	var deck_pos: Vector3 = flat + cross * 5.5 + Vector3(0.0, 22.6, 0.0)
	_box(body, Vector3(3.0, 0.4, length - 2.0), deck_pos, deck, rot, 500.0)
	_collider(body, Vector3(3.0, 0.4, length - 2.0), deck_pos, rot)
	_box(body, Vector3(0.25, 0.05, length - 2.0), flat + cross * 4.15 + Vector3(0.0, 22.83, 0.0), yellow, rot, 300.0)
	for k: int in range(-2, 3):
		var bench_pos: Vector3 = flat + cross * 6.4 + along * float(k) * 6.0 + Vector3(0.0, 23.15, 0.0)
		_box(body, Vector3(0.6, 0.7, 2.0), bench_pos, yellow, rot, 250.0)
	var canopy_pos: Vector3 = flat + cross * 5.5 + Vector3(0.0, 27.4, 0.0)
	_box(body, Vector3(3.2, 0.18, length - 4.0), canopy_pos, V607.canopy_material(), rot, 300.0)
	_box(body, Vector3(0.14, 0.06, length - 6.0), canopy_pos + Vector3(0.0, -0.13, 0.0), V607.lamp_material(), rot, 250.0)
	for k: int in range(4):
		var post: Vector3 = flat + cross * 6.85 + along * (float(k) - 1.5) * 8.0 + Vector3(0.0, 25.1, 0.0)
		_box(body, Vector3(0.14, 4.6, 0.14), post, _mat("post", Color(0.22, 0.24, 0.28), 0.5, 0.5), rot, 250.0)
	var sign_label: Label3D = Label3D.new()
	sign_label.name = "StationSign"
	sign_label.text = "STASIUN LIZIBA"
	sign_label.font_size = 96
	sign_label.pixel_size = 0.012
	sign_label.modulate = Color(0.1, 0.25, 0.4)
	sign_label.transform = Transform3D(_heading(-cross), flat + cross * 6.9 + Vector3(0.0, 26.0, 0.0))
	sign_label.visibility_range_end = 200.0
	sign_label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(sign_label)


# ---------- Kereta ----------

func _build_trains() -> void:
	for train: int in range(2):
		for i: int in range(CARS_PER_TRAIN):
			var car: MonoCar = MonoCar.new()
			car.name = "Train%d_Car%d" % [train + 1, i + 1]
			car.collision_layer = 8
			car.collision_mask = 0
			car.sync_to_physics = false
			car.add_to_group("damageable")
			add_child(car)
			var nose: int = 0
			if i == 0:
				nose = 1
			elif i == CARS_PER_TRAIN - 1:
				nose = -1
			_dress_car(car, nose)
			_collider(car, Vector3(3.4, 4.0, CAR_LENGTH), Vector3(0.0, 2.8, 0.0))
			_cars.append(car)
			_car_offsets.append(float(train) * _total * 0.5 - float(i) * CAR_SPACING)


func _dress_car(car: Node3D, nose: int) -> void:
	var silver: StandardMaterial3D = _mat("silver", Color(0.88, 0.9, 0.93), 0.3, 0.45)
	var teal: StandardMaterial3D = _mat("teal", Color(0.0, 0.62, 0.7), 0.4, 0.2)
	var dark: StandardMaterial3D = _mat("window", Color(0.05, 0.08, 0.12), 0.1, 0.7)
	var under: StandardMaterial3D = _mat("under", Color(0.2, 0.22, 0.25), 0.7, 0.3)
	var body_len: float = CAR_LENGTH if nose == 0 else CAR_LENGTH - 2.0
	var shift: float = -float(nose) * 1.0
	var r: float = TRAIN_RANGE
	_box(car, Vector3(3.4, 4.0, body_len), Vector3(0.0, 2.8, shift), silver, Basis.IDENTITY, r)
	_box(car, Vector3(3.46, 0.35, body_len + 0.02), Vector3(0.0, 1.6, shift), teal, Basis.IDENTITY, r)
	_box(car, Vector3(3.46, 1.2, body_len - 1.0), Vector3(0.0, 3.3, shift), dark, Basis.IDENTITY, r)
	_box(car, Vector3(2.0, 0.8, CAR_LENGTH - 1.0), Vector3(0.0, 0.4, 0.0), under, Basis.IDENTITY, r)
	for side: float in [-1.45, 1.45]:
		_box(car, Vector3(0.4, 1.4, CAR_LENGTH - 0.6), Vector3(side, 0.1, 0.0), silver, Basis.IDENTITY, r)
	var orange: StandardMaterial3D = _mat("livery_orange", Color(0.96, 0.45, 0.08), 0.4, 0.2)
	var door: StandardMaterial3D = _mat("door", Color(0.34, 0.37, 0.42), 0.35, 0.5)
	_box(car, Vector3(3.47, 0.14, body_len + 0.03), Vector3(0.0, 1.95, shift), orange, Basis.IDENTITY, r)
	for dz: float in [-1.6, 1.6]:
		_box(car, Vector3(3.49, 2.7, 1.1), Vector3(0.0, 2.55, shift + dz), door, Basis.IDENTITY, r)
		_box(car, Vector3(3.51, 1.0, 0.8), Vector3(0.0, 3.25, shift + dz), dark, Basis.IDENTITY, r)
		_box(car, Vector3(3.52, 2.7, 0.05), Vector3(0.0, 2.55, shift + dz), under, Basis.IDENTITY, r)
	for bz: float in [-BOGIE_HALF, BOGIE_HALF]:
		for side: float in [-1.68, 1.68]:
			_box(car, Vector3(0.08, 0.6, 1.8), Vector3(side, 0.3, bz), under, Basis.IDENTITY, r)
	if nose == 0:
		return
	var d: float = float(nose)
	var prism: PrismMesh = PrismMesh.new()
	prism.left_to_right = 0.0
	prism.size = Vector3(2.0, 4.0, 3.4)
	var cone: MeshInstance3D = MeshInstance3D.new()
	cone.mesh = prism
	cone.material_override = silver
	cone.transform = Transform3D(Basis(Vector3(0.0, 0.0, d), Vector3.UP, Vector3(-d, 0.0, 0.0)), Vector3(0.0, 2.8, d * 3.0))
	cone.visibility_range_end = r
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	car.add_child(cone)
	var lamp: StandardMaterial3D = _mat("lamp_front", Color(1.0, 0.97, 0.85), 0.3, 0.0, 2.5)
	if nose < 0:
		lamp = _mat("lamp_rear", Color(1.0, 0.1, 0.08), 0.3, 0.0, 2.0)
	for side: float in [-1.0, 1.0]:
		_box(car, Vector3(0.45, 0.25, 0.2), Vector3(side, 1.15, d * 3.88), lamp, Basis.IDENTITY, r)


func _place_cars() -> void:
	for i: int in range(_cars.size()):
		_place_car(i)


func _place_car(i: int) -> void:
	var s: float = _head + _car_offsets[i]
	var front: Vector3 = _sample(s + BOGIE_HALF)
	var back: Vector3 = _sample(s - BOGIE_HALF)
	_cars[i].transform = Transform3D(_heading(front - back), (front + back) * 0.5)
