class_name NpcCrowdManager
extends Node3D

const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const Life = preload("res://scripts/visuals/v6_10_life.gd")
const Layout = preload("res://scripts/world/biome_layout.gd")
const FALLBACK := [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const FAR_DISTANCE := 180.0
const FAR_INTERVAL := 0.25
const MID_DISTANCE := 90.0
const MID_INTERVAL := 0.066
const BEHIND_INTERVAL := 0.4
const COARSE_DISTANCE := 450.0
const COARSE_INTERVAL := 0.5
const NPC_VIEW_RANGE := 200.0
const CAMEL_VIEW_RANGE := 320.0

const ROLE_CITY := 0
const ROLE_PARK := 1
const ROLE_CANDI := 2
const ROLE_TREK := 3
const ROLE_BEACH := 4
const ROLE_ARMY := 5
const ROLE_CAMEL := 6
## Kelompok rute pesisir selatan; tampilannya memakai ROLE_BEACH.
const ROLE_COAST := 7
const COAST_DRY_MAX_Z := 1225.0
const POOL_CENTER := Vector2(-1065.0, -975.0)
const POOL_CLEAR_RADIUS := 42.0
const VARIANTS := 4


## Penggabung bentuk sederhana menjadi satu ArrayMesh berwarna per-vertex.
class MeshKit extends RefCounted:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()

	func vert(p: Vector3, n: Vector3, c: Color) -> int:
		verts.append(p)
		norms.append(n)
		cols.append(c)
		return verts.size() - 1

	# Godot memakai muka depan searah jarum jam; urutan dibetulkan otomatis.
	func tri(i: int, j: int, k: int) -> void:
		var face := (verts[j] - verts[i]).cross(verts[k] - verts[i])
		if face.dot(norms[i] + norms[j] + norms[k]) > 0.0:
			idx.append_array(PackedInt32Array([i, k, j]))
		else:
			idx.append_array(PackedInt32Array([i, j, k]))

	func ball(center: Vector3, radii: Vector3, c: Color, segs: int = 8, rings: int = 5) -> void:
		var base := verts.size()
		for r in rings + 1:
			var lat := PI * r / rings - PI * 0.5
			for s in segs + 1:
				var lon := TAU * s / segs
				var d := Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
				vert(center + d * radii, (d / radii).normalized(), c)
		for r in rings:
			for s in segs:
				var i := base + r * (segs + 1) + s
				var k := i + segs + 1
				tri(i, i + 1, k)
				tri(i + 1, k + 1, k)

	func tube(p0: Vector3, p1: Vector3, r0: float, r1: float, c: Color, sz: float = 1.0, segs: int = 7) -> void:
		var base := verts.size()
		for s in segs + 1:
			var a := TAU * s / segs
			var d := Vector3(cos(a), 0.0, sin(a) * sz)
			var n := Vector3(cos(a), 0.0, sin(a) / sz).normalized()
			vert(p0 + d * r0, n, c)
			vert(p1 + d * r1, n, c)
		for s in segs:
			var i := base + s * 2
			tri(i, i + 2, i + 1)
			tri(i + 2, i + 3, i + 1)
		var up := (p1 - p0).normalized()
		_cap(p0, r0, -up, c, sz, segs)
		_cap(p1, r1, up, c, sz, segs)

	func _cap(p: Vector3, r: float, n: Vector3, c: Color, sz: float, segs: int) -> void:
		var mid := vert(p, n, c)
		for s in segs + 1:
			var a := TAU * s / segs
			vert(p + Vector3(cos(a), 0.0, sin(a) * sz) * r, n, c)
		for s in segs:
			tri(mid, mid + 1 + s, mid + 2 + s)

	func box(center: Vector3, size: Vector3, c: Color) -> void:
		var h := size * 0.5
		for axis in 3:
			for side: float in [-1.0, 1.0]:
				var n := Vector3.ZERO
				n[axis] = side
				var u := Vector3.ZERO
				u[(axis + 1) % 3] = h[(axis + 1) % 3]
				var v := Vector3.ZERO
				v[(axis + 2) % 3] = h[(axis + 2) % 3]
				var o := center + n * h[axis]
				var i := vert(o - u - v, n, c)
				vert(o + u - v, n, c)
				vert(o + u + v, n, c)
				vert(o - u + v, n, c)
				tri(i, i + 1, i + 2)
				tri(i, i + 2, i + 3)

	func commit(mat: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_COLOR] = cols
		arrays[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, mat)
		return mesh


## Pabrik mesh bersama. Hasil: [badan, anggota gerak...].
class HumanFactory extends RefCounted:
	static func human(role: int, v: int, mat: Material) -> Array:
		var skins := [Color(0.93, 0.74, 0.58), Color(0.78, 0.56, 0.40), Color(0.60, 0.42, 0.29), Color(0.85, 0.65, 0.48)]
		var hairs := [Color(0.08, 0.06, 0.05), Color(0.25, 0.14, 0.07), Color(0.12, 0.09, 0.07), Color(0.55, 0.38, 0.18)]
		var tops := [Color(0.20, 0.36, 0.62), Color(0.72, 0.22, 0.20), Color(0.88, 0.86, 0.80), Color(0.18, 0.48, 0.40), Color(0.85, 0.58, 0.14), Color(0.45, 0.24, 0.52), Color(0.80, 0.38, 0.22), Color(0.24, 0.55, 0.68)]
		var bottoms := [Color(0.16, 0.20, 0.30), Color(0.30, 0.27, 0.22), Color(0.13, 0.13, 0.14), Color(0.42, 0.36, 0.26)]
		var skin: Color = skins[v]
		var hair: Color = hairs[(v + role) % 4]
		var top: Color = tops[(v + role * 3) % 8]
		var pants: Color = bottoms[v]
		var shoe := Color(0.10, 0.08, 0.07)
		var sleeve_long := true
		if role == ROLE_CANDI or role == ROLE_TREK:
			top = [Color(0.86, 0.74, 0.52), Color(0.90, 0.48, 0.18), Color(0.82, 0.82, 0.74), Color(0.36, 0.55, 0.66)][v]
			pants = Color(0.46, 0.39, 0.26)
			sleeve_long = false
		elif role == ROLE_BEACH:
			top = [Color(0.95, 0.66, 0.20), Color(0.20, 0.70, 0.74), Color(0.93, 0.42, 0.52), Color(0.95, 0.93, 0.88)][v]
			shoe = Color(0.55, 0.38, 0.22)
			sleeve_long = false
		elif role == ROLE_ARMY:
			top = Color(0.29, 0.33, 0.16)
			pants = Color(0.25, 0.29, 0.14)

		var body := MeshKit.new()
		body.tube(Vector3(0, 0.86, 0), Vector3(0, 1.02, 0), 0.155, 0.14, pants, 0.68)
		body.tube(Vector3(0, 1.00, 0), Vector3(0, 1.05, 0), 0.148, 0.148, shoe, 0.68)
		body.tube(Vector3(0, 1.05, 0), Vector3(0, 1.42, 0), 0.142, 0.205, top, 0.60)
		body.ball(Vector3(0, 1.41, 0), Vector3(0.235, 0.085, 0.125), top)
		body.tube(Vector3(0, 1.45, 0), Vector3(0, 1.57, 0), 0.055, 0.052, skin)
		body.ball(Vector3(0, 1.67, 0), Vector3(0.112, 0.138, 0.122), skin, 10, 7)
		for sx: float in [-0.042, 0.042]:
			body.box(Vector3(sx, 1.685, -0.116), Vector3(0.026, 0.016, 0.012), Color(0.08, 0.06, 0.05))
		body.ball(Vector3(0, 1.665, -0.122), Vector3(0.018, 0.028, 0.018), skin, 6, 4)
		if role == ROLE_ARMY:
			var helm := Color(0.23, 0.27, 0.12)
			body.ball(Vector3(0, 1.755, 0.005), Vector3(0.150, 0.100, 0.162), helm, 10, 5)
			body.box(Vector3(0, 1.22, -0.125), Vector3(0.30, 0.24, 0.06), helm)
			body.box(Vector3(0, 1.22, 0.17), Vector3(0.28, 0.34, 0.12), pants)
			body.box(Vector3(0.05, 1.17, -0.20), Vector3(0.52, 0.065, 0.05), shoe)
			body.box(Vector3(0.14, 1.09, -0.20), Vector3(0.06, 0.12, 0.04), shoe)
		else:
			body.ball(Vector3(0, 1.725, 0.02), Vector3(0.124, 0.108, 0.133), hair, 10, 5)
			if v % 2 == 1 and role != ROLE_CANDI and role != ROLE_TREK:
				body.ball(Vector3(0, 1.62, 0.075), Vector3(0.11, 0.15, 0.07), hair)
		if role == ROLE_CANDI or role == ROLE_TREK or (role == ROLE_BEACH and v < 2):
			var straw: Color = [Color(0.88, 0.76, 0.48), Color(0.72, 0.60, 0.40), Color(0.92, 0.90, 0.82), Color(0.55, 0.42, 0.26)][v]
			body.tube(Vector3(0, 1.765, 0), Vector3(0, 1.785, 0), 0.25, 0.23, straw, 1.0, 10)
			body.tube(Vector3(0, 1.785, 0), Vector3(0, 1.875, 0), 0.125, 0.095, straw, 1.0, 10)
		elif role == ROLE_CITY and v == 2:
			body.ball(Vector3(0, 1.775, 0), Vector3(0.128, 0.068, 0.138), Color(0.14, 0.18, 0.28))
			body.box(Vector3(0, 1.765, -0.15), Vector3(0.14, 0.018, 0.09), Color(0.14, 0.18, 0.28))
		if role == ROLE_CANDI or role == ROLE_TREK:
			var pack: Color = [Color(0.55, 0.18, 0.14), Color(0.15, 0.30, 0.45), Color(0.20, 0.34, 0.18), Color(0.60, 0.40, 0.12)][v]
			body.box(Vector3(0, 1.22, 0.19), Vector3(0.28, 0.38, 0.16), pack)
			body.ball(Vector3(0, 1.45, 0.18), Vector3(0.17, 0.07, 0.09), pack.darkened(0.2))

		var parts: Array = [body.commit(mat)]
		var leg := MeshKit.new()
		var bare := role == ROLE_BEACH
		leg.tube(Vector3(0, 0.02, 0), Vector3(0, -0.44, 0), 0.093, 0.068, pants)
		leg.tube(Vector3(0, -0.42, 0), Vector3(0, -0.83, 0), 0.068, 0.048, skin if bare else pants)
		leg.ball(Vector3(0, -0.855, -0.045), Vector3(0.072, 0.05, 0.135), shoe)
		var leg_mesh := leg.commit(mat)
		var arm := MeshKit.new()
		arm.tube(Vector3(0, 0.0, 0), Vector3(0, -0.29, 0), 0.062, 0.048, top)
		arm.tube(Vector3(0, -0.28, 0), Vector3(0, -0.54, -0.045), 0.046, 0.034, top if sleeve_long else skin)
		arm.ball(Vector3(0, -0.59, -0.05), Vector3(0.035, 0.058, 0.042), skin, 6, 4)
		var arm_mesh := arm.commit(mat)
		parts.append_array([leg_mesh, leg_mesh, arm_mesh, arm_mesh])
		return parts

	static func camel(v: int, mat: Material) -> Array:
		var fur: Color = [Color(0.76, 0.57, 0.33), Color(0.62, 0.44, 0.25), Color(0.84, 0.68, 0.45), Color(0.55, 0.38, 0.22)][v]
		var cloth: Color = [Color(0.70, 0.14, 0.12), Color(0.12, 0.32, 0.55), Color(0.45, 0.18, 0.45), Color(0.10, 0.45, 0.35)][v]
		var robe: Color = [Color(0.93, 0.90, 0.80), Color(0.30, 0.42, 0.60), Color(0.80, 0.55, 0.30), Color(0.88, 0.86, 0.82)][v]
		var skin := Color(0.70, 0.50, 0.34)
		var body := MeshKit.new()
		body.ball(Vector3(0, 1.62, 0), Vector3(0.40, 0.45, 0.88), fur, 10, 7)
		body.ball(Vector3(0, 2.02, 0.08), Vector3(0.29, 0.32, 0.40), fur)
		body.tube(Vector3(0, 1.66, -0.68), Vector3(0, 2.46, -1.22), 0.21, 0.11, fur)
		body.ball(Vector3(0, 2.52, -1.36), Vector3(0.14, 0.14, 0.29), fur)
		for sx: float in [-0.09, 0.09]:
			body.ball(Vector3(sx, 2.66, -1.22), Vector3(0.035, 0.08, 0.035), fur, 6, 3)
			body.ball(Vector3(sx * 1.4, 2.56, -1.46), Vector3(0.025, 0.025, 0.025), Color(0.05, 0.04, 0.03), 6, 3)
		body.tube(Vector3(0, 1.10, 1.02), Vector3(0, 1.72, 0.82), 0.035, 0.06, fur)
		body.box(Vector3(0, 2.24, 0.08), Vector3(0.62, 0.10, 0.66), cloth)
		for sx: float in [-0.385, 0.385]:
			body.box(Vector3(sx, 1.88, 0.08), Vector3(0.06, 0.62, 0.56), cloth)
		# penunggang
		body.tube(Vector3(0, 2.28, 0.10), Vector3(0, 2.84, 0.06), 0.17, 0.19, robe, 0.65)
		body.ball(Vector3(0, 3.02, 0.04), Vector3(0.11, 0.13, 0.12), skin)
		body.ball(Vector3(0, 3.11, 0.06), Vector3(0.15, 0.09, 0.16), Color(0.94, 0.92, 0.86))
		body.box(Vector3(0, 2.96, 0.17), Vector3(0.20, 0.26, 0.05), Color(0.94, 0.92, 0.86))
		for sx: float in [-1.0, 1.0]:
			body.tube(Vector3(sx * 0.14, 2.36, 0.08), Vector3(sx * 0.46, 2.08, -0.22), 0.09, 0.07, robe)
			body.tube(Vector3(sx * 0.46, 2.08, -0.22), Vector3(sx * 0.48, 1.58, -0.14), 0.065, 0.05, robe)
			body.ball(Vector3(sx * 0.48, 1.54, -0.18), Vector3(0.06, 0.05, 0.12), Color(0.16, 0.10, 0.06), 6, 3)
			body.tube(Vector3(sx * 0.19, 2.74, 0.06), Vector3(sx * 0.14, 2.46, -0.30), 0.055, 0.035, robe)
		var leg := MeshKit.new()
		leg.tube(Vector3(0, 0.05, 0), Vector3(0, -0.66, 0.03), 0.15, 0.07, fur)
		leg.tube(Vector3(0, -0.64, 0.03), Vector3(0, -1.27, 0), 0.07, 0.055, fur.darkened(0.1))
		leg.ball(Vector3(0, -1.29, -0.02), Vector3(0.10, 0.06, 0.13), fur.darkened(0.35), 8, 4)
		var leg_mesh := leg.commit(mat)
		return [body.commit(mat), leg_mesh, leg_mesh, leg_mesh, leg_mesh]


class Pedestrian extends Kit.Creature:
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	var t := 0.0
	var way := 1.0
	var speed := 1.5
	var phase := 0.0
	var limbs: Array[Node3D] = []
	var segments: Array = []
	var far := false
	var lod_t := 0.0
	var down_time := 0.0
	var landed := false
	var npc_role := 0
	var part_meshes: Array = []
	var body_mi: MeshInstance3D
	var route: Array = []
	var route_i := 0
	var route_closed := false
	var pause_t := 0.0
	var step_interval := 0.0
	var coarse := false
	var coarse_acc := 0.0
	var unseen := false

	func build() -> void:
		entity_type = "npc"
		points = 80 if npc_role == ROLE_CAMEL else 50
		respawn_delay = 10.0
		var camel := npc_role == ROLE_CAMEL
		var view := CAMEL_VIEW_RANGE if camel else NPC_VIEW_RANGE
		body_mi = _mesh_node(self, part_meshes[0], view)
		var joints: Array
		if camel:
			joints = [Vector3(-0.24, 1.35, -0.55), Vector3(0.24, 1.35, -0.55), Vector3(-0.24, 1.35, 0.55), Vector3(0.24, 1.35, 0.55)]
		else:
			# urutan: kaki kiri, kaki kanan, lengan kiri, lengan kanan
			joints = [Vector3(-0.09, 0.905, 0), Vector3(0.09, 0.905, 0), Vector3(-0.27, 1.42, 0), Vector3(0.27, 1.42, 0)]
		for i in joints.size():
			var joint := Kit.pivot(self, joints[i])
			var mi := _mesh_node(joint, part_meshes[i + 1], view)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			limbs.append(joint)
		if camel:
			Kit.shape(self, Vector3(1.0, 3.0, 2.6), Vector3(0, 1.55, -0.2))
		else:
			Kit.shape(self, Vector3(0.6, 1.85, 0.45), Vector3(0, 0.93, 0))

	func _mesh_node(parent: Node, mesh: Mesh, view: float) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.visibility_range_end = view
		parent.add_child(mi)
		return mi

	func respawn() -> void:
		if segments.is_empty():
			return
		route = segments[randi() % segments.size()]
		route_closed = route.size() > 2 and (route[0] as Vector3).distance_to(route[route.size() - 1]) < 0.5
		route_i = randi() % maxi(route.size() - 1, 1)
		a = route[route_i]
		b = route[mini(route_i + 1, route.size() - 1)]
		t = randf()
		way = 1.0 if randf() < 0.5 else -1.0
		match npc_role:
			ROLE_CAMEL:
				speed = randf_range(0.8, 1.0)
			ROLE_BEACH, ROLE_CANDI, ROLE_PARK:
				speed = randf_range(0.7, 1.3)
			ROLE_ARMY:
				speed = 1.4
			_:
				speed = randf_range(1.1, 2.0)
		pause_t = 0.0
		lod_t = randf() * FAR_INTERVAL
		if route.size() < 2:
			rotation.y = PI / 2.0
		_place(a.lerp(b, t))

	func revive() -> void:
		landed = false
		down_time = 0.0
		scale = Vector3.ONE
		rotation = Vector3.ZERO
		visible = true
		set_fade(0.0)
		body_mi.rotation = Vector3.ZERO
		for limb in limbs:
			limb.rotation = Vector3.ZERO
		super()

	func _physics_process(delta: float) -> void:
		if not is_destroyed:
			panic_time = maxf(panic_time - delta, 0.0)
			alive_update(delta)
			return
		timer -= delta
		if timer <= 0.0:
			revive()
			return
		if not landed:
			vel.y -= 18.0 * delta
			position += vel * delta
			rotation += spin * delta
			# anggota badan terkulai-kibas selama melayang
			for i in limbs.size():
				limbs[i].rotation.x = sin(timer * 17.0 + i * 1.7) * 1.3
				limbs[i].rotation.z = cos(timer * 13.0 + i * 2.3) * 0.7
			var lift := 0.45 if npc_role == ROLE_CAMEL else 0.18
			var g := Kit.ground(height_fn, position.x, position.z) + lift
			if position.y <= g and vel.y < 0.0:
				position.y = g
				landed = true
				var side := PI / 2.0 if randf() < 0.5 else -PI / 2.0
				if npc_role == ROLE_CAMEL:
					rotation = Vector3(0.0, rotation.y, side)
				else:
					rotation = Vector3(side, rotation.y, 0.0)
				for limb in limbs:
					limb.rotation = Vector3(0.0, 0.0, randf_range(-0.4, 0.4))
				Kit.fx("spawn_smoke_puff", [get_parent(), global_position, Color(0.62, 0.55, 0.43, 0.7)])
			return
		down_time += delta
		if down_time > 3.0:
			# memudar lalu mengecil (mengecil tetap terlihat di renderer Compatibility)
			var f := clampf((down_time - 3.0) / 1.2, 0.0, 1.0)
			set_fade(f)
			scale = Vector3.ONE * maxf(1.0 - f, 0.05)
			visible = f < 1.0

	func _place(p: Vector3) -> void:
		position = Vector3(p.x, Kit.ground(height_fn, p.x, p.z), p.z)

	func _rest() -> void:
		for limb in limbs:
			limb.rotation = Vector3.ZERO
		body_mi.position.y = 0.0
		body_mi.rotation = Vector3.ZERO

	func _advance_segment() -> void:
		var last := route.size() - 2
		if t >= 1.0:
			if route_i < last or route_closed:
				route_i = 0 if route_i >= last else route_i + 1
				t = 0.0
			else:
				t = 1.0
				way = -1.0
				_maybe_pause()
		elif t <= 0.0:
			if route_i > 0 or route_closed:
				route_i = last if route_i <= 0 else route_i - 1
				t = 1.0
			else:
				t = 0.0
				way = 1.0
				_maybe_pause()
		a = route[route_i]
		b = route[route_i + 1]

	func _maybe_pause() -> void:
		if npc_role != ROLE_CITY and panic_time <= 0.0 and randf() < 0.6:
			pause_t = randf_range(1.5, 5.0)
			_rest()

	func glide(step: float) -> void:
		panic_time = maxf(panic_time - step, 0.0)
		if route.size() < 2:
			return
		if pause_t > 0.0:
			pause_t -= step
			return
		t += way * speed * step / maxf(a.distance_to(b), 0.1)
		if t >= 1.0 or t <= 0.0:
			_advance_segment()
		var p := a.lerp(b, clampf(t, 0.0, 1.0))
		var dir := (b - a) * way
		rotation.y = atan2(-dir.x, -dir.z)
		position.x = p.x
		position.z = p.z
		_place(p)

	func alive_update(delta: float) -> void:
		if route.size() < 2:
			return
		if coarse:
			coarse_acc += delta
			if coarse_acc < COARSE_INTERVAL:
				return
			delta = coarse_acc
			coarse_acc = 0.0
		elif step_interval > 0.0:
			# seluruh langkah diperjarang; delta diakumulasi agar kecepatan tetap
			lod_t += delta
			if lod_t < step_interval:
				return
			delta = lod_t
			lod_t = 0.0
		var run := panic_time > 0.0
		if run:
			# lari menjauhi ancaman sepanjang jalur
			pause_t = 0.0
			way = 1.0 if (b - a).dot(position - threat) >= 0.0 else -1.0
		elif pause_t > 0.0:
			pause_t -= delta
			return
		var v := 5.5 if run else speed
		t += way * v * delta / maxf(a.distance_to(b), 0.1)
		if t >= 1.0 or t <= 0.0:
			_advance_segment()
		var p := a.lerp(b, clampf(t, 0.0, 1.0))
		var dir := (b - a) * way
		rotation.y = atan2(-dir.x, -dir.z)
		var camel := npc_role == ROLE_CAMEL
		phase += delta * v * (2.4 if camel else 3.6)
		position.x = p.x
		position.z = p.z
		_place(p)
		if unseen:
			return
		var swing := sin(phase) * (0.9 if run else 0.48)
		body_mi.rotation.z = sin(phase) * (0.025 if camel else 0.045)
		if camel:
			# langkah unta: dua kaki di sisi yang sama bergerak serempak
			for i in limbs.size():
				limbs[i].rotation.x = swing * (0.7 if i % 2 == 0 else -0.7)
			body_mi.position.y = absf(cos(phase)) * 0.05
		else:
			limbs[0].rotation.x = swing
			limbs[1].rotation.x = -swing
			limbs[2].rotation.x = -swing * 0.8
			limbs[3].rotation.x = swing * 0.8
			if npc_role == ROLE_ARMY:
				limbs[2].rotation.x = 0.55
				limbs[3].rotation.x = 0.75
			body_mi.position.y = absf(cos(phase)) * 0.025


@export var npc_count := 36
@export var camel_count := 2

var _npcs: Array = []
var _scan := 0.0
var _drone_prev := Vector3.ZERO
var _drone_cache := Kit.DroneCache.new()
var _mat: StandardMaterial3D
var _mesh_cache: Dictionary = {}

func _init() -> void:
	add_to_group("npc_crowd_manager")

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for n in _npcs:
		n.queue_free()
	_npcs.clear()
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var city := _segments(world_data)
	var park := _park_routes(world_data)
	if park.is_empty():
		park = city
	var quota := {
		ROLE_PARK: roundi(npc_count * 0.08),
		ROLE_CANDI: roundi(npc_count * 0.10),
		ROLE_TREK: roundi(npc_count * 0.08),
		ROLE_BEACH: roundi(npc_count * 0.10),
		ROLE_COAST: roundi(npc_count * 0.08),
		ROLE_ARMY: roundi(npc_count * 0.14),
	}
	var used := 0
	for role: int in quota:
		used += int(quota[role])
	quota[ROLE_CITY] = maxi(npc_count - used, 0)
	quota[ROLE_CAMEL] = camel_count
	var routes := {
		ROLE_CITY: city,
		ROLE_PARK: park,
		ROLE_CANDI: _candi_routes(),
		ROLE_TREK: _trek_routes(),
		ROLE_BEACH: _beach_routes(world_data),
		ROLE_ARMY: _army_routes(),
		ROLE_CAMEL: _camel_routes(),
		ROLE_COAST: _coast_routes(),
	}
	# buang rute yang menyentuh air (laut, muara sungai, kolam curug)
	city = _dry_routes(city)
	for key: int in routes:
		if key != ROLE_ARMY:
			routes[key] = _dry_routes(routes[key])
	for role: int in quota:
		var list: Array = routes[role]
		if list.is_empty():
			list = city
		for i in int(quota[role]):
			var p := Pedestrian.new()
			p.height_fn = h
			var look: int = ROLE_BEACH if role == ROLE_COAST else role
			p.npc_role = look
			p.part_meshes = _parts(look, i % VARIANTS)
			p.segments = list
			# dua prajurit pertama berjaga diam di gerbang, unta disebar merata
			if role == ROLE_ARMY and i < 2 and list.size() > 2:
				p.segments = [list[i]]
			elif role == ROLE_ARMY and list.size() > 2:
				p.segments = list.slice(2)
			add_child(p)
			p.build()
			p.respawn()
			_npcs.append(p)
	v6_10_refresh()

func _parts(role: int, v: int) -> Array:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.vertex_color_use_as_albedo = true
		_mat.vertex_color_is_srgb = true
		_mat.roughness = 0.9
	var key := role * 10 + v
	if not _mesh_cache.has(key):
		if role == ROLE_CAMEL:
			_mesh_cache[key] = HumanFactory.camel(v, _mat)
		else:
			_mesh_cache[key] = HumanFactory.human(role, v, _mat)
	return _mesh_cache[key]

func _to_v3(v: Variant) -> Vector3:
	if v is Vector2:
		return Vector3(v.x, 0, v.y)
	return v

func _anchor(const_name: String, fallback: Vector2) -> Vector2:
	var v: Variant = Kit.layout_const(const_name, fallback)
	if v is Vector2:
		return v
	if v is Vector3:
		return Vector2(v.x, v.z)
	return fallback

func _on_road(p: Vector2) -> bool:
	var script: Script = Layout
	for m: Dictionary in script.get_script_method_list():
		if m["name"] == "get_road_info":
			var info: Variant = script.call("get_road_info", p.x, p.y)
			if info is Dictionary:
				return float(info.get("factor", 0.0)) > 0.05
	return Layout.get_road_factor(p.x, p.y) > 0.05

## Memecah jalur tiap ~20 m dan menggeser titik yang jatuh di jalan ke samping.
func _safe_route(points: Array) -> Array:
	var out: Array = []
	for i in points.size() - 1:
		var from: Vector2 = points[i]
		var to: Vector2 = points[i + 1]
		var side := (to - from).normalized().orthogonal()
		var steps := maxi(1, ceili(from.distance_to(to) / 20.0))
		for k in range(0 if i == 0 else 1, steps + 1):
			var p := from.lerp(to, float(k) / steps)
			for off: float in [0.0, 14.0, -14.0, 28.0, -28.0]:
				if not _on_road(p + side * off):
					p += side * off
					break
			out.append(_to_v3(p))
	return out

func _loop(center: Vector2, radius: float, count: int = 10) -> Array:
	var pts: Array = []
	for i in count + 1:
		var ang := TAU * (i % count) / count
		pts.append(center + Vector2(cos(ang), sin(ang)) * radius)
	return pts

func _segments(world_data: Dictionary) -> Array:
	var out: Array = []
	var raw: Variant = world_data.get("sidewalk_segments", [])
	if raw is PackedVector3Array:
		# daftar datar: setiap 2 titik = 1 segmen
		for i in range(0, raw.size() - 1, 2):
			out.append([raw[i], raw[i + 1]])
		raw = []
	for s in raw:
		if s is Dictionary:
			var a: Variant = s.get("start", s.get("from"))
			var b: Variant = s.get("end", s.get("to"))
			if a != null and b != null:
				out.append([_to_v3(a), _to_v3(b)])
		elif (s is Array or s is PackedVector3Array or s is PackedVector2Array) and s.size() >= 2:
			out.append([_to_v3(s[0]), _to_v3(s[1])])
	if out.is_empty():
		# trotoar cadangan: 7 m di kedua sisi jalan grid
		for i in FALLBACK.size() - 1:
			for road: float in FALLBACK:
				for side: float in [-7.0, 7.0]:
					var lo: float = FALLBACK[i] + 8.0
					var hi: float = FALLBACK[i + 1] - 8.0
					out.append([Vector3(lo, 0, road + side), Vector3(hi, 0, road + side)])
					out.append([Vector3(road + side, 0, lo), Vector3(road + side, 0, hi)])
	return out

func _park_routes(world_data: Dictionary) -> Array:
	var out: Array = []
	var parks: Variant = world_data.get("parks", [])
	if not parks is Array:
		return out
	for park: Variant in parks:
		var item: Variant = park
		if item is Dictionary and item.get("rect") is Rect2:
			item = item["rect"]
		var c: Variant = null
		var r := 10.0
		if item is Rect2:
			c = item.get_center()
			r = minf(item.size.x, item.size.y) * 0.35
		elif item is Dictionary:
			c = item.get("center", item.get("position", item.get("pos")))
			if item.has("radius"):
				r = float(item["radius"]) * 0.6
		elif item is Vector2 or item is Vector3:
			c = item
		if c is Vector2 or c is Vector3:
			var v := _to_v3(c)
			out.append(_safe_route(_loop(Vector2(v.x, v.z), maxf(r, 4.0), 8)))
	return out

func _candi_routes() -> Array:
	var c := _anchor("CANDI_CENTER", Layout.FOREST_TRAILHEAD + Vector2(-90.0, -80.0))
	var out: Array = []
	for r: float in [24.0, 32.0, 42.0]:
		out.append(_safe_route(_loop(c, r, 12)))
	return out

func _pyramid() -> Vector2:
	return _anchor("PYRAMID_CENTER", Layout.DESERT_CAMP + Vector2(190.0, -190.0))

func _trek_routes() -> Array:
	var p := _pyramid()
	var start: Vector2 = Layout.DESERT_CAMP
	var dir := (p - start).normalized()
	var side := dir.orthogonal()
	var out: Array = []
	for off: float in [-18.0, -6.0, 8.0, 20.0]:
		out.append(_safe_route([start + side * off + dir * 25.0, start.lerp(p, 0.45) + side * off * 1.8, p - dir * 75.0 + side * off]))
	return out

func _camel_routes() -> Array:
	var p := _pyramid()
	var camp: Vector2 = Layout.DESERT_CAMP
	var start := camp + Vector2(-230.0, 120.0)
	var out: Array = []
	for off: float in [0.0, 14.0]:
		var shift := Vector2(off, off)
		out.append(_safe_route([start + shift, camp + Vector2(-70.0, -55.0) + shift, p + Vector2(-110.0, -30.0) + shift, p + Vector2(20.0, -100.0) + shift]))
	return out

func _beach_routes(world_data: Dictionary) -> Array:
	var info: Dictionary = world_data.get("lake_info", {})
	var cv := _to_v3(info.get("center", Layout.LAKE_CENTER))
	var center := Vector2(cv.x, cv.z)
	var radius := float(info.get("radius", Layout.LAKE_RADIUS))
	var beach := _anchor("LAKE_BEACH", center + Vector2(radius + 12.0, 0.0))
	var mid := (beach - center).angle()
	var out: Array = []
	for ring: float in [8.0, 14.0, 22.0]:
		var pts: Array = []
		for i in 7:
			var ang := mid + lerpf(-0.32, 0.32, i / 6.0)
			pts.append(center + Vector2(cos(ang), sin(ang)) * (radius + ring))
		out.append(_safe_route(pts))
	return out

## Pejalan kaki di pantai laut selatan, mengapit muara sungai dekat pelabuhan.
func _coast_routes() -> Array:
	return [
		[Vector3(-790.0, 0, 1208.0), Vector3(-700.0, 0, 1208.0)],
		[Vector3(-945.0, 0, 1214.0), Vector3(-862.0, 0, 1214.0)],
		[Vector3(-788.0, 0, 1221.0), Vector3(-715.0, 0, 1221.0)],
	]

func _is_water(p: Vector3) -> bool:
	if p.z > COAST_DRY_MAX_Z:
		return true
	if Vector2(p.x, p.z).distance_to(POOL_CENTER) < POOL_CLEAR_RADIUS:
		return true
	if p.z >= 732.0:
		var river_x: float = -816.0 + 40.0 * sin((p.z - 544.0) / 110.0)
		return absf(p.x - river_x) < 14.0
	return false

func _dry_routes(list: Array) -> Array:
	var out: Array = []
	for route: Array in list:
		var wet := false
		for i in route.size():
			var from: Vector3 = route[i]
			var to: Vector3 = route[mini(i + 1, route.size() - 1)]
			var steps := maxi(1, ceili(from.distance_to(to) / 8.0))
			for k in steps + 1:
				if _is_water(from.lerp(to, float(k) / steps)):
					wet = true
					break
			if wet:
				break
		if not wet:
			out.append(route)
	return out

## Indeks 0 dan 1 = pos jaga gerbang, sisanya rute patroli.
func _army_routes() -> Array:
	var rect: Rect2 = Layout.MILITARY_RECT
	var center: Vector2 = Layout.MILITARY_CENTER
	var gate := _anchor("MILITARY_GATE", Vector2(rect.position.x, center.y))
	var out: Array = [
		[_to_v3(gate + Vector2(3.0, -11.0))],
		[_to_v3(gate + Vector2(3.0, 11.0))],
		[_to_v3(gate + Vector2(12.0, -12.0)), _to_v3(gate + Vector2(12.0, -48.0))],
		[_to_v3(gate + Vector2(12.0, 12.0)), _to_v3(gate + Vector2(12.0, 48.0))],
	]
	for inset: float in [30.0, 120.0]:
		var r := rect.grow(-inset)
		var loop: Array = []
		for p: Vector2 in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y), r.position]:
			loop.append(_to_v3(p))
		out.append(loop)
	return out

## Ledakan payload: NPC dalam radius terpental. Mengembalikan jumlah yang jatuh.
func trigger_blast_in_radius(blast_origin: Vector3, radius: float, force: float = 18.0, damage: float = 100.0) -> int:
	var count := 0
	for n in _npcs:
		var d: float = n.global_position.distance_to(blast_origin)
		if d > radius:
			continue
		var falloff := 1.0 - 0.6 * d / maxf(radius, 0.1)
		if n.blast(blast_origin, force * falloff, damage * falloff):
			count += 1
			if count <= 6:
				Kit.fx("spawn_smoke_puff", [self, n.global_position, Color(0.62, 0.55, 0.43, 0.7)])
	notify_explosion(blast_origin, radius * 2.0)
	return count

## Panggil saat ada ledakan supaya warga sekitar panik.
func notify_explosion(pos: Vector3, radius: float = 25.0) -> void:
	for n in _npcs:
		if n.global_position.distance_to(pos) < radius:
			n.panic(pos, 6.0)

func _find_rig(cam: Camera3D) -> Node:
	var node: Node = cam
	while node != null:
		if node.has_method("is_in_forward_cone"):
			return node
		node = node.get_parent()
	return get_tree().get_first_node_in_group("camera_rig")

## Ring LOD: hanya frekuensi animasi yang turun, mesh tidak pernah disembunyikan.
func _update_rings() -> void:
	var cam := _v39_camera()
	if cam == null:
		return
	var cam_pos := cam.global_position
	var forward := -cam.global_transform.basis.z
	for n in _npcs:
		var pos: Vector3 = n.global_position
		var d := pos.distance_to(cam_pos)
		var front := true
		if d > 0.1:
			front = forward.dot((pos - cam_pos) / d) > -0.2
		n.far = d > FAR_DISTANCE
		n.coarse = d > COARSE_DISTANCE
		n.unseen = d > (CAMEL_VIEW_RANGE if n.npc_role == ROLE_CAMEL else NPC_VIEW_RANGE) + 10.0
		if d < 30.0:
			n.step_interval = 0.0
		elif not front:
			n.step_interval = BEHIND_INTERVAL
		elif d > FAR_DISTANCE:
			n.step_interval = FAR_INTERVAL
		elif d > MID_DISTANCE:
			n.step_interval = MID_INTERVAL
		else:
			n.step_interval = 0.0

var _scan_acc: float = 0.0

var _v39_cam: Camera3D

func _v39_camera() -> Camera3D:
	if not is_instance_valid(_v39_cam) or not _v39_cam.current:
		_v39_cam = get_viewport().get_camera_3d()
	return _v39_cam

var _v39_hidden: Dictionary = {}

var _rr := 0
var _glide_acc: Dictionary = {}

var _rig: Node

func _v50_cam_call(method: String, fallback: Vector3) -> Vector3:
	if not is_instance_valid(_rig):
		_rig = get_tree().get_first_node_in_group("camera_rig")
	if _rig != null and _rig.has_method(method):
		return _rig.call(method)
	return fallback

func _v39_step(delta: float) -> void:
	var cam := _v39_camera()
	var cp: Vector3 = _v50_cam_call("get_cam_pos", cam.global_position) if cam != null else Vector3.ZERO
	var fwd: Vector3 = _v50_cam_call("get_cam_forward", -cam.global_transform.basis.z) if cam != null else Vector3.ZERO
	var count := _npcs.size()
	var budget := 6
	var next_rr := _rr
	for k in count:
		var i := (_rr + k) % count
		var n = _npcs[i]
		if n.is_destroyed:
			if _v39_hidden.erase(n):
				n.visible = true
			if not n.is_physics_processing():
				n.set_physics_process(true)
			continue
		if n.is_physics_processing():
			n.set_physics_process(false)
		if cam != null:
			var off: Vector3 = n.global_position - cp
			var d2 := off.length_squared()
			var dot := fwd.dot(off)
			if d2 > 115.0 * 115.0 or (d2 > 25.0 * 25.0 and dot < 0.0):
				_v39_hidden[n] = true
				n.visible = false
				_glide_acc.erase(n)
				continue
			if _v39_hidden.erase(n):
				n.visible = true
			if d2 > 25.0 * 25.0 and (d2 > 50.0 * 50.0 or dot < 0.25 * sqrt(d2)):
				if not _glide_acc.has(n):
					n._rest()
				var acc: float = minf(_glide_acc.get(n, 0.0) + delta, 0.5)
				if acc >= 0.33 and budget > 0:
					budget -= 1
					next_rr = (i + 1) % count
					n.glide(acc)
					acc = 0.0
				_glide_acc[n] = acc
				continue
		_glide_acc.erase(n)
		n._physics_process(delta)
	_rr = next_rr
	_v6_shadows(cp, cam != null)

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_v40_tick(delta)
	VehicleActor.perf_ms("npc", t0)

func _v40_tick(delta: float) -> void:
	_v39_step(delta)
	_scan_acc += delta
	if _scan_acc < 0.25:
		return
	var step := _scan_acc
	_scan_acc = 0.0
	_scan_step(step)


func _scan_step(delta: float) -> void:
	_scan += delta
	if _scan < 0.2:
		return
	_update_rings()
	var drone := _drone_cache.fetch(self)
	if drone:
		var pos := drone.global_position
		var speed := pos.distance_to(_drone_prev) / _scan
		_drone_prev = pos
		for n in _npcs:
			var d: float = n.global_position.distance_to(pos)
			if d < 9.0 or (d < 18.0 and speed > 15.0):
				n.panic(pos, 3.0)
	_scan = 0.0

var _v6_blobs: MultiMeshInstance3D

func v6_10_refresh() -> void:
	_v6_blobs = Life.blobs(self, _npcs.size())

func _v6_shadows(cp: Vector3, has_cam: bool) -> void:
	for i in _npcs.size():
		var n: Pedestrian = _npcs[i]
		var size_xz: Vector2 = Vector2.ZERO
		if has_cam and n.visible and not n.is_destroyed and n.position.distance_squared_to(cp) < 3600.0:
			size_xz = Vector2(1.5, 2.8) if n.npc_role == ROLE_CAMEL else Vector2(0.85, 0.85)
		Life.put(_v6_blobs, i, n.position + Vector3(0.0, 0.05, 0.0), size_xz, n.rotation.y)

func reset_all() -> void:
	for n in _npcs:
		n.revive()
