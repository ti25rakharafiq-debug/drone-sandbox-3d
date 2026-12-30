class_name WildlifeFishManager
extends Node3D

const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const Life = preload("res://scripts/visuals/v6_10_life.gd")
const LAYOUT_PATH := "res://scripts/world/biome_layout.gd"
const TERRAIN_PATH := "res://scripts/world/terrain_chunk_builder.gd"
const FAR_DISTANCE := 240.0
const FAR_INTERVAL := 0.28
const FISH_SLEEP_DISTANCE := 280.0
const SLEEP_DISTANCE := 340.0
const FOOT_OFFSET := 0.06
const SEA_LIMIT_Z := 1205.0
const POOL_CENTER := Vector2(-1065.0, -975.0)
const POOL_CLEAR_RADIUS := 42.0
const MOUNTAIN_CENTER := Vector2(-1280.0, -1200.0)
const MOUNTAIN_STEEP_RADIUS := 280.0
const VIEW_BEAST := 420.0
const VIEW_LARGE := 620.0
const VIEW_BIRD := 520.0
const VIEW_FISH := 220.0
const GROUND_INTERVAL := 0.1

## Pembuat mesh gabungan: satu draw call per bagian bergerak, di-cache per spesies.
class Mesher:
	static var cache: Dictionary = {}
	static var mats: Dictionary = {}

	static func material(unshaded: bool) -> StandardMaterial3D:
		if not mats.has(unshaded):
			var m := StandardMaterial3D.new()
			m.vertex_color_use_as_albedo = true
			m.vertex_color_is_srgb = true
			m.roughness = 0.9
			if unshaded:
				m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mats[unshaded] = m
		return mats[unshaded]

	## parts: [pos, size, warna, rot (opsional), bulat (opsional)]
	static func mesh(key: String, parts: Array, unshaded: bool) -> ArrayMesh:
		if cache.has(key):
			return cache[key]
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		for part: Array in parts:
			var pos: Vector3 = part[0]
			var size: Vector3 = part[1]
			var color: Color = part[2]
			var rot: Vector3 = part[3] if part.size() > 3 else Vector3.ZERO
			var round_part: bool = part.size() > 4 and part[4]
			var src: Array
			if round_part:
				var sphere := SphereMesh.new()
				sphere.radius = 0.5
				sphere.height = 1.0
				sphere.radial_segments = 8
				sphere.rings = 4
				src = sphere.get_mesh_arrays()
			else:
				var box := BoxMesh.new()
				box.size = size
				src = box.get_mesh_arrays()
			var basis := Basis.from_euler(rot)
			var base := verts.size()
			var src_verts: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
			var src_normals: PackedVector3Array = src[Mesh.ARRAY_NORMAL]
			var src_indices: PackedInt32Array = src[Mesh.ARRAY_INDEX]
			for i in src_verts.size():
				var v: Vector3 = src_verts[i]
				var n: Vector3 = src_normals[i]
				if round_part:
					v *= size
					n = (n / size).normalized()
				verts.append(basis * v + pos)
				normals.append(basis * n)
				colors.append(color)
			for i in src_indices:
				indices.append(base + i)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		var out := ArrayMesh.new()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(0, material(unshaded))
		cache[key] = out
		return out

	static func attach(parent: Node3D, key: String, parts: Array, shadow: bool = false, unshaded: bool = false) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh(key, parts, unshaded)
		mi.visibility_range_end = VIEW_LARGE
		if not shadow:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mi)
		return mi

## Akses BiomeLayout secara defensif (konstanta/fungsi baru boleh belum ada).
class Land:
	static var script_ref: Script
	static var consts: Dictionary = {}
	static var has_road_info := false

	static func init() -> void:
		script_ref = load(LAYOUT_PATH)
		consts = script_ref.get_script_constant_map()
		has_road_info = false
		for m in script_ref.get_script_method_list():
			if m["name"] == "get_road_info":
				has_road_info = true

	static func point(key: String, fallback: Vector2) -> Vector2:
		var v: Variant = consts.get(key, fallback)
		if v is Vector2:
			return v
		if v is Vector3:
			return Vector2(v.x, v.z)
		return fallback

	static func road(x: float, z: float) -> float:
		if has_road_info:
			var info: Dictionary = script_ref.call("get_road_info", x, z)
			return float(info.get("factor", 0.0))
		return float(script_ref.call("get_road_factor", x, z))

	## Laut selatan, kolam curug, dan lereng curam gunung terlarang untuk satwa darat.
	static func forbidden(p: Vector2) -> bool:
		return p.y > SEA_LIMIT_Z or p.distance_squared_to(POOL_CENTER) < (POOL_CLEAR_RADIUS * POOL_CLEAR_RADIUS) or p.distance_squared_to(MOUNTAIN_CENTER) < (MOUNTAIN_STEEP_RADIUS * MOUNTAIN_STEEP_RADIUS)

	static func clear(p: Vector2) -> bool:
		if forbidden(p):
			return false
		var lake := point("LAKE_CENTER", Vector2(-816, 544))
		var lake_r := float(consts.get("LAKE_RADIUS", 290.0))
		return road(p.x, p.y) < 0.05 and p.distance_to(lake) > lake_r * 1.12

	## Titik aman terdekat dari yang diminta (spiral keluar).
	static func safe(p: Vector2) -> Vector2:
		if clear(p):
			return p
		for ring in range(1, 16):
			for k in 8:
				var q := p + Vector2.from_angle(k * TAU / 8.0) * ring * 14.0
				if clear(q):
					return q
		return p

## Satwa & burung: terpental melengkung, hilang, lalu kembali ke kawanannya.
class Animal extends Kit.Creature:
	var herd: Array = []
	var puff := Color(0.55, 0.45, 0.32, 0.75)
	var air_time := 0.0

	func _physics_process(delta: float) -> void:
		if not is_destroyed:
			panic_time = maxf(panic_time - delta, 0.0)
			alive_update(delta)
			return
		timer -= delta
		if timer <= 0.0:
			revive()
			return
		if not visible:
			return
		air_time += delta
		vel.y -= 18.0 * delta
		position += vel * delta
		rotation += spin * delta
		var g := Kit.ground(height_fn, position.x, position.z) + rest_offset
		if (position.y <= g and vel.y < 0.0) or air_time > 2.5:
			position.y = maxf(position.y, g)
			Kit.fx("spawn_smoke_puff", [get_parent(), global_position, puff])
			visible = false

	func blast(origin: Vector3, force: float, damage: float) -> bool:
		var down := super(origin, force, damage)
		if down:
			air_time = 0.0
			set_physics_process(true)
			Kit.fx("spawn_smoke_puff", [get_parent(), global_position, puff])
		return down

	func revive() -> void:
		visible = true
		air_time = 0.0
		rotation = Vector3.ZERO
		set_physics_process(true)
		super()

	## Anggota kawanan yang masih hidup, atau null.
	func mate() -> Node3D:
		for other in herd:
			if other != self and is_instance_valid(other) and not other.is_destroyed:
				return other
		return null

## Satwa darat semua spesies.
class Beast extends Animal:
	var fauna_id := "deer"
	var home := Vector2.ZERO
	var roam := 30.0
	var band: Dictionary = {}
	var slot := Vector2.ZERO
	var model: Node3D
	var legs: Array[Node3D] = []
	var head_pivot: Node3D
	var tail_pivot: Node3D
	var segments: Array[Node3D] = []
	var walk_v := 1.6
	var run_v := 8.0
	var phase := 0.0
	var far := false
	var near_pov := false
	var lod_acc := 0.0
	var ground_t := 0.0
	var ground_y := 0.0

	func build(id: String) -> void:
		fauna_id = id
		respawn_delay = 12.0
		phase = randf() * TAU
		model = Node3D.new()
		add_child(model)
		match id:
			"camel": _camel()
			"rabbit": _rabbit()
			"cat": _cat()
			"snake": _snake()
			"elephant": _elephant()
			"giraffe": _giraffe()
			"lion": _predator("lion", Color(0.82, 0.62, 0.28), 1.35, 110)
			"tiger": _predator("tiger", Color(0.95, 0.47, 0.05), 1.35, 120)
			"wolf": _predator("wolf", Color(0.5, 0.52, 0.55), 1.15, 90)
			"boar": _hoofed("boar", Color(0.22, 0.17, 0.14), 0.55, 70)
			_: _hoofed("deer", Color(0.66, 0.39, 0.18), 0.95, 80)

	func _finish(size: Vector3, s: float) -> void:
		model.scale = Vector3.ONE * s
		Kit.shape(self, size * s, Vector3(0, size.y * s * 0.5, 0))

	func _legs(id: String, x: float, z: float, h: float, w: float, color: Color) -> void:
		for sx in [-x, x]:
			for sz in [-z, z]:
				var leg := Kit.pivot(model, Vector3(sx, h, sz))
				Mesher.attach(leg, id + "_leg", [[Vector3(0, -h * 0.5, 0), Vector3(w, h, w), color]])
				legs.append(leg)

	func _camel() -> void:
		points = 90
		kill_damage = 10.0
		walk_v = 1.8
		var c := Color(0.72, 0.5, 0.25)
		Mesher.attach(model, "camel_body", [
			[Vector3(0, 1.65, 0), Vector3(0.85, 0.75, 1.9), c],
			[Vector3(0, 2.1, -0.3), Vector3(0.7, 0.8, 0.7), c.darkened(0.12), Vector3.ZERO, true],
			[Vector3(0, 2.1, 0.5), Vector3(0.7, 0.8, 0.7), c.darkened(0.12), Vector3.ZERO, true]], true)
		head_pivot = Kit.pivot(model, Vector3(0, 1.8, -0.9))
		Mesher.attach(head_pivot, "camel_head", [
			[Vector3(0, 0.45, -0.3), Vector3(0.28, 1.15, 0.3), c, Vector3(-0.55, 0, 0)],
			[Vector3(0, 1.0, -0.8), Vector3(0.36, 0.34, 0.7), c]])
		_legs("camel", 0.3, 0.7, 1.3, 0.19, c.darkened(0.28))
		_finish(Vector3(1.0, 2.9, 2.6), 1.25)

	func _rabbit() -> void:
		points = 40
		kill_damage = 1.0
		walk_v = 2.6
		run_v = 10.0
		var c := Color(0.86, 0.74, 0.55)
		Mesher.attach(model, "rabbit_body", [
			[Vector3(0, 0.38, 0.05), Vector3(0.4, 0.42, 0.65), c, Vector3.ZERO, true],
			[Vector3(0, 0.62, -0.3), Vector3(0.3, 0.3, 0.32), c, Vector3.ZERO, true],
			[Vector3(-0.08, 0.96, -0.24), Vector3(0.08, 0.48, 0.05), c.darkened(0.15), Vector3(0.2, 0, 0.15)],
			[Vector3(0.08, 0.96, -0.24), Vector3(0.08, 0.48, 0.05), c.darkened(0.15), Vector3(0.2, 0, -0.15)],
			[Vector3(0, 0.45, 0.4), Vector3(0.17, 0.17, 0.17), Color.WHITE, Vector3.ZERO, true]])
		_legs("rabbit", 0.13, 0.2, 0.24, 0.1, c.darkened(0.2))
		_finish(Vector3(0.55, 1.1, 0.9), 1.9)

	func _cat() -> void:
		points = 50
		kill_damage = 1.0
		walk_v = 1.4
		var c := Color(0.93, 0.83, 0.6)
		Mesher.attach(model, "cat_body", [
			[Vector3(0, 0.45, 0), Vector3(0.34, 0.32, 0.72), c],
			[Vector3(0, 0.68, -0.45), Vector3(0.36, 0.3, 0.3), c],
			[Vector3(-0.19, 0.9, -0.45), Vector3(0.17, 0.24, 0.06), c.darkened(0.25), Vector3(0, 0, 0.45)],
			[Vector3(0.19, 0.9, -0.45), Vector3(0.17, 0.24, 0.06), c.darkened(0.25), Vector3(0, 0, -0.45)]])
		tail_pivot = Kit.pivot(model, Vector3(0, 0.52, 0.36))
		Mesher.attach(tail_pivot, "cat_tail", [
			[Vector3(0, 0.12, 0.26), Vector3(0.09, 0.09, 0.58), c, Vector3(-0.45, 0, 0)],
			[Vector3(0, 0.25, 0.53), Vector3(0.11, 0.11, 0.14), Color(0.2, 0.16, 0.12), Vector3(-0.45, 0, 0)]])
		_legs("cat", 0.12, 0.25, 0.32, 0.09, c.darkened(0.15))
		_finish(Vector3(0.55, 1.0, 1.1), 1.9)

	func _snake() -> void:
		points = 60
		kill_damage = 2.0
		walk_v = 0.9
		run_v = 4.0
		var c := Color(0.55, 0.33, 0.12)
		for i in 8:
			var seg := Kit.pivot(model, Vector3(0, 0.12, -0.9 + i * 0.27))
			var w := 0.24 - i * 0.022
			var key := "snake_%d" % i
			var parts: Array = [[Vector3.ZERO, Vector3(w, w * 0.8, 0.31), c if i % 2 == 0 else Color(0.22, 0.14, 0.07)]]
			if i == 0:
				parts.append([Vector3(0, 0.03, -0.2), Vector3(0.3, 0.17, 0.3), c])
				parts.append([Vector3(0, 0.02, -0.42), Vector3(0.04, 0.02, 0.18), Color.RED])
			Mesher.attach(seg, key, parts)
			segments.append(seg)
		_finish(Vector3(0.7, 0.45, 2.4), 1.8)

	func _elephant() -> void:
		points = 150
		kill_damage = 25.0
		walk_v = 1.2
		run_v = 5.5
		var c := Color(0.47, 0.48, 0.52)
		Mesher.attach(model, "elephant_body", [
			[Vector3(0, 2.1, 0.2), Vector3(1.9, 1.7, 2.8), c],
			[Vector3(0, 2.45, -1.55), Vector3(1.3, 1.3, 1.0), c],
			[Vector3(-1.05, 2.5, -1.4), Vector3(1.1, 1.4, 0.14), c.darkened(0.14), Vector3(0, -0.35, 0)],
			[Vector3(1.05, 2.5, -1.4), Vector3(1.1, 1.4, 0.14), c.darkened(0.14), Vector3(0, 0.35, 0)],
			[Vector3(-0.42, 1.75, -2.3), Vector3(0.13, 0.13, 0.95), Color.IVORY, Vector3(0.3, 0, 0)],
			[Vector3(0.42, 1.75, -2.3), Vector3(0.13, 0.13, 0.95), Color.IVORY, Vector3(0.3, 0, 0)]], true)
		head_pivot = Kit.pivot(model, Vector3(0, 2.3, -2.05))
		Mesher.attach(head_pivot, "elephant_trunk", [
			[Vector3(0, -0.45, -0.15), Vector3(0.42, 1.0, 0.42), c, Vector3(0.3, 0, 0)],
			[Vector3(0, -1.3, -0.35), Vector3(0.28, 0.9, 0.28), c.darkened(0.1), Vector3(0.1, 0, 0)]])
		_legs("elephant", 0.65, 0.95, 1.3, 0.55, c.darkened(0.2))
		_finish(Vector3(2.4, 3.3, 4.4), 1.25)

	func _giraffe() -> void:
		points = 130
		kill_damage = 15.0
		walk_v = 1.6
		var c := Color(0.93, 0.72, 0.28)
		var spot := Color(0.45, 0.22, 0.07)
		var body: Array = [[Vector3(0, 2.4, 0), Vector3(0.85, 0.9, 1.7), c]]
		for z in [-0.5, 0.15, 0.6]:
			body.append([Vector3(0, 2.87, z), Vector3(0.45, 0.06, 0.34), spot])
			body.append([Vector3(-0.44, 2.4, z), Vector3(0.05, 0.4, 0.34), spot])
			body.append([Vector3(0.44, 2.4, z), Vector3(0.05, 0.4, 0.34), spot])
		Mesher.attach(model, "giraffe_body", body, true)
		head_pivot = Kit.pivot(model, Vector3(0, 2.7, -0.75))
		var neck: Array = [
			[Vector3(0, 1.1, -0.5), Vector3(0.34, 2.6, 0.36), c, Vector3(-0.42, 0, 0)],
			[Vector3(0, 2.35, -1.2), Vector3(0.42, 0.4, 0.8), c],
			[Vector3(-0.12, 2.7, -1.0), Vector3(0.07, 0.32, 0.07), spot],
			[Vector3(0.12, 2.7, -1.0), Vector3(0.07, 0.32, 0.07), spot]]
		for i in 3:
			neck.append([Vector3(0, 0.45 + i * 0.65, -0.21 - i * 0.29), Vector3(0.38, 0.24, 0.4), spot, Vector3(-0.42, 0, 0)])
		Mesher.attach(head_pivot, "giraffe_neck", neck, true)
		_legs("giraffe", 0.3, 0.62, 2.0, 0.2, c.darkened(0.2))
		_finish(Vector3(1.1, 5.4, 2.8), 1.15)

	func _predator(id: String, c: Color, s: float, score: int) -> void:
		points = score
		kill_damage = 8.0
		walk_v = 2.0
		run_v = 9.0
		var body: Array = [
			[Vector3(0, 0.95, 0), Vector3(0.62, 0.6, 1.5), c],
			[Vector3(0, 1.3, -0.95), Vector3(0.52, 0.48, 0.5), c],
			[Vector3(0, 1.18, -1.3), Vector3(0.28, 0.24, 0.3), c.lightened(0.35)],
			[Vector3(-0.19, 1.62, -0.9), Vector3(0.14, 0.2, 0.08), c.darkened(0.3)],
			[Vector3(0.19, 1.62, -0.9), Vector3(0.14, 0.2, 0.08), c.darkened(0.3)]]
		if id == "lion":
			var mane := Color(0.4, 0.2, 0.06)
			body.append([Vector3(0, 1.3, -0.72), Vector3(1.0, 1.0, 0.62), mane, Vector3.ZERO, true])
		elif id == "tiger":
			for z in [-0.45, -0.12, 0.21, 0.54]:
				body.append([Vector3(0, 0.96, z), Vector3(0.66, 0.63, 0.11), Color(0.06, 0.04, 0.03)])
		Mesher.attach(model, id + "_body", body, true)
		tail_pivot = Kit.pivot(model, Vector3(0, 1.05, 0.75))
		var tip := Color(0.4, 0.2, 0.06) if id == "lion" else c.darkened(0.6)
		Mesher.attach(tail_pivot, id + "_tail", [
			[Vector3(0, 0, 0.4), Vector3(0.14, 0.14, 0.85), c],
			[Vector3(0, 0, 0.88), Vector3(0.2, 0.2, 0.22), tip]])
		_legs(id, 0.22, 0.55, 0.7, 0.18, c.darkened(0.18))
		_finish(Vector3(0.9, 1.7, 2.6), s)

	func _hoofed(id: String, c: Color, h: float, score: int) -> void:
		points = score
		kill_damage = 8.0
		walk_v = 1.4
		run_v = 9.0
		var head_y := h + (0.85 if id == "deer" else 0.3)
		var body: Array = [
			[Vector3(0, h + 0.2, 0), Vector3(0.6, 0.6, 1.3), c],
			[Vector3(0, head_y, -0.8), Vector3(0.34, 0.34, 0.5), c]]
		for sx in [-0.14, 0.14]:
			if id == "deer":
				body.append([Vector3(sx * 1.8, head_y + 0.45, -0.75), Vector3(0.06, 0.55, 0.06), Color(0.85, 0.78, 0.62), Vector3(0, 0, -sx * 2.0)])
			else:
				body.append([Vector3(sx, head_y - 0.12, -1.1), Vector3(0.05, 0.05, 0.2), Color.IVORY])
		if id == "deer":
			body.append([Vector3(0, h - 0.06, 0), Vector3(0.5, 0.14, 1.1), c.lightened(0.45)])
			body.append([Vector3(0, h + 0.28, 0.67), Vector3(0.36, 0.36, 0.08), Color(0.95, 0.90, 0.80)])
		Mesher.attach(model, id + "_body", body, true)
		_legs(id, 0.2, 0.45, h, 0.14, c.darkened(0.3))
		_finish(Vector3(0.8, h + 0.8, 1.8), 1.2)

	func _random_point() -> Vector2:
		for attempt in 8:
			var q := home + Vector2.from_angle(randf() * TAU) * sqrt(randf()) * roam
			if Land.clear(q):
				return q
		return home

	func _snap(p: Vector2) -> Vector3:
		return Vector3(p.x, Kit.ground(height_fn, p.x, p.y) + FOOT_OFFSET, p.y)

	func respawn() -> void:
		if not band.has("goal"):
			band["goal"] = _random_point()
		var p := Land.safe(home + slot)
		position = _snap(p)
		ground_y = position.y
		ground_t = 0.0
		rotation = Vector3(0, randf() * TAU, 0)

	func alive_update(delta: float) -> void:
		var step := delta
		if far:
			lod_acc += delta
			if lod_acc < FAR_INTERVAL:
				return
			step = lod_acc
		lod_acc = 0.0
		var run := panic_time > 0.0
		var here := Vector2(position.x, position.z)
		var goal: Vector2 = band["goal"]
		var to := goal + slot - here
		if run:
			to = here - Vector2(threat.x, threat.z)
		elif to.length() < 2.5:
			band["goal"] = _random_point()
			return
		var dir := to.normalized()
		var v := run_v if run else walk_v
		var next := here + dir * v * step
		# kawanan yang panik tidak boleh kabur jauh dari wilayahnya
		next = home + (next - home).limit_length(roam * 1.8)
		if Land.forbidden(next):
			band["goal"] = home
			return
		ground_t -= step
		if ground_t <= 0.0:
			ground_t = GROUND_INTERVAL
			ground_y = _snap(next).y
		position = Vector3(next.x, ground_y, next.y)
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.y), minf(step * 6.0, 1.0))
		phase += step * v * (5.0 if fauna_id == "rabbit" else 2.6)
		if far:
			return
		_animate(run)

	func _animate(run: bool) -> void:
		var amp := 0.7 if run else 0.42
		model.rotation.z = sin(phase) * 0.035 if near_pov and segments.is_empty() else 0.0
		for i in legs.size():
			legs[i].rotation.x = sin(phase + (PI if i == 1 or i == 2 else 0.0)) * amp
		if fauna_id == "rabbit":
			position.y += absf(sin(phase * 0.5)) * 0.8
		if head_pivot:
			head_pivot.rotation.x = sin(phase * 0.5) * 0.09
		if tail_pivot:
			tail_pivot.rotation.y = sin(phase * 0.7) * 0.45
		for i in segments.size():
			segments[i].position.x = sin(phase * 1.8 - i * 0.9) * 0.2
			segments[i].rotation.y = cos(phase * 1.8 - i * 0.9) * 0.5

class Camel extends Beast:
	func build_camel() -> void:
		build("camel")

class Bird extends Animal:
	var center := Vector3.ZERO
	var radius := 40.0
	var angle := 0.0
	var speed := 9.0
	var phase := 0.0
	var wings: Array[Node3D] = []
	var far := false
	var lod_acc := 0.0
	var eagle := false
	var floor_y := 0.0
	var floor_msec := 0

	func build() -> void:
		points = 100 if eagle else 60
		kill_damage = 1.0
		respawn_delay = 12.0
		puff = Color(0.85, 0.82, 0.76, 0.8)
		var tone := 0 if randf() < 0.6 else 1
		var feather := Color(0.15, 0.13, 0.12) if tone == 0 else Color(0.9, 0.9, 0.92)
		if eagle:
			tone = 2
			feather = Color(0.32, 0.18, 0.08)
		Mesher.attach(self, "bird_body_%d" % tone, [
			[Vector3.ZERO, Vector3(0.25, 0.22, 0.8), feather],
			[Vector3(0, 0.02, -0.48), Vector3(0.1, 0.08, 0.2), Color.ORANGE]])
		for side in [-1.0, 1.0]:
			var w := Kit.pivot(self, Vector3(side * 0.12, 0.05, 0))
			Mesher.attach(w, "bird_wing_%d_%d" % [tone, int(side)], [[Vector3(side * 0.48, 0, 0), Vector3(0.95, 0.04, 0.35), feather]])
			wings.append(w)
		Kit.shape(self, Vector3(2.0, 0.6, 1.0), Vector3.ZERO)

	func respawn() -> void:
		radius = randf_range(50.0, 130.0) if eagle else randf_range(20.0, 70.0)
		angle = randf() * TAU
		speed = randf_range(7.0, 12.0)
		# ketinggian relatif terhadap terrain supaya tidak menembus bukit
		center.y = Kit.ground(height_fn, center.x, center.z) + randf_range(40.0, 105.0)
		floor_msec = 0
		_orbit()

	func _orbit() -> void:
		var p := center + Vector3(cos(angle) * radius, sin(angle * 2.0) * 4.0, sin(angle) * radius)
		var now := Time.get_ticks_msec()
		if now >= floor_msec:
			floor_msec = now + 300
			floor_y = Kit.ground(height_fn, p.x, p.z) + 15.0
		p.y = maxf(p.y, floor_y)
		position = p
		rotation.y = atan2(sin(angle), -cos(angle))

	func alive_update(delta: float) -> void:
		var step := delta
		if far:
			lod_acc += delta
			if lod_acc < FAR_INTERVAL:
				return
			step = lod_acc
		lod_acc = 0.0
		angle += step * speed * (2.0 if panic_time > 0.0 else 1.0) / radius
		_orbit()
		if far:
			return
		phase += step * 8.0
		wings[0].rotation.z = -sin(phase) * 0.6
		wings[1].rotation.z = sin(phase) * 0.6

## Ikan digerakkan manager (boids); kelas ini hanya visual, damage & respawn.
class Fish extends Kit.Creature:
	var lake := Vector3.ZERO
	var lake_radius := 40.0
	var anchor := Vector3.ZERO
	var school := 0
	var swim := Vector3.ZERO
	var tail: Node3D
	var phase := 0.0
	var near_pov := false

	func build() -> void:
		points = 20
		kill_damage = 1.0
		respawn_delay = 6.0
		var kind_index := school % 4
		var colors := [Color(1.0, 0.42, 0.0), Color(1.0, 0.95, 0.9), Color(0.75, 0.85, 1.0), Color(0.05, 0.5, 1.0)]
		var c: Color = colors[kind_index]
		var patch := Color(1.0, 0.25, 0.02) if kind_index == 1 else c.lightened(0.4)
		var model := Node3D.new()
		model.scale = Vector3.ONE * 2.2
		add_child(model)
		Mesher.attach(model, "fish_body_%d" % kind_index, [
			[Vector3.ZERO, Vector3(0.3, 0.26, 0.75), c, Vector3.ZERO, true],
			[Vector3(0, 0.12, -0.05), Vector3(0.14, 0.05, 0.28), patch]], false, true)
		tail = Kit.pivot(model, Vector3(0, 0, 0.35))
		Mesher.attach(tail, "fish_tail_%d" % kind_index, [[Vector3(0, 0, 0.14), Vector3(0.3, 0.05, 0.26), c]], false, true)
		Kit.shape(self, Vector3(0.8, 0.7, 1.8), Vector3(0, 0, 0.2))
		phase = randf() * TAU

	func respawn() -> void:
		var a := randf() * TAU
		var r := sqrt(randf()) * 16.0
		position = anchor + Vector3(cos(a) * r, 0, sin(a) * r)
		swim = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized() * 2.0
		rotation = Vector3.ZERO

	func _physics_process(delta: float) -> void:
		if not is_destroyed:
			panic_time = maxf(panic_time - delta, 0.0)
			return
		# ikan mati mengapung di permukaan
		timer -= delta
		position.y = move_toward(position.y, lake.y + 0.1, delta * 1.5)
		rotation.z = move_toward(rotation.z, PI, delta * 4.0)
		if timer <= 0.0:
			revive()

	func revive() -> void:
		rotation = Vector3.ZERO
		super()

@export var beast_count := 4
@export var bird_count := 8
@export var fish_count := 16
@export var camel_count := 4
@export var eagle_count := 2
@export var rabbit_count := 5
@export var cat_count := 3
@export var snake_count := 3
@export var elephant_count := 2
@export var giraffe_count := 2
@export var lion_count := 2
@export var tiger_count := 2
@export var wolf_count := 3

var _animals: Array = []
var _fish: Array = []
var _schools: Array = []
var _anchors: Array[Vector3] = []
var _scan := 0.0
var _fish_acc := 0.0
var _height := Callable()
var _terrain: Variant = null
var _seed := 0
var _drone_cache := Kit.DroneCache.new()

func _init() -> void:
	add_to_group("wildlife_manager")
	add_to_group("wildlife_fish_manager")

func _sample_terrain(x: float, z: float) -> float:
	return float(_terrain.sample_height(x, z, _seed))

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for n in _animals + _fish:
		n.queue_free()
	_animals.clear()
	_fish.clear()
	_schools.clear()
	_anchors.clear()
	Land.init()
	_height = height_fn
	if not _height.is_valid():
		_height = world_data.get("height_fn", Callable())
	if not _height.is_valid() and (world_data.has("world_seed") or world_data.has("seed")):
		_seed = int(world_data.get("world_seed", world_data.get("seed", 0)))
		_terrain = load(TERRAIN_PATH).new()
		_height = _sample_terrain

	var camp := Land.point("DESERT_CAMP", Vector2(935, -901))
	var oasis := Land.point("OASIS_CENTER", camp + Vector2(-150, 120))
	var pyramid := Land.point("PYRAMID_CENTER", camp + Vector2(180, -170))
	var candi := Land.point("CANDI_CENTER", Land.point("FOREST_TRAILHEAD", Vector2(-731, -663)) + Vector2(-70, -60))

	# [spesies, jumlah, pusat kawanan, radius jelajah]
	_spawn_band("camel", clampi(camel_count, 0, 8), oasis + Vector2(55, 30), 45.0)
	_spawn_band("rabbit", ceili(rabbit_count * 0.5), camp + Vector2(-70, 45), 28.0)
	_spawn_band("rabbit", floori(rabbit_count * 0.5), oasis + Vector2(-45, 35), 28.0)
	_spawn_band("cat", cat_count, pyramid + Vector2(-80, 70), 30.0)
	_spawn_band("snake", ceili(snake_count * 0.5), camp + Vector2(65, 60), 20.0)
	_spawn_band("snake", floori(snake_count * 0.5), pyramid + Vector2(75, 75), 20.0)
	_spawn_band("elephant", elephant_count, candi + Vector2(75, 45), 35.0)
	_spawn_band("giraffe", giraffe_count, candi + Vector2(-70, 60), 35.0)
	_spawn_band("lion", lion_count, candi + Vector2(120, -55), 28.0)
	_spawn_band("tiger", tiger_count, candi + Vector2(-110, -50), 28.0)
	_spawn_band("wolf", wolf_count, candi + Vector2(20, 130), 40.0)
	_spawn_band("deer", ceili(beast_count * 0.6), candi + Vector2(150, 90), 45.0)
	_spawn_band("boar", floori(beast_count * 0.4), candi + Vector2(-40, -110), 35.0)

	var info: Dictionary = world_data.get("lake_info", {})
	var lake_xz := Land.point("LAKE_CENTER", Vector2(-816, 544))
	var c: Variant = info.get("center")
	if c is Vector2:
		lake_xz = c
	elif c is Vector3:
		lake_xz = Vector2(c.x, c.z)
	var surface := float(info.get("surface_y", 0.0))
	var lake := Vector3(lake_xz.x, surface, lake_xz.y)
	var lake_radius := float(info.get("radius", Land.consts.get("LAKE_RADIUS", 290.0)))

	for i in bird_count:
		var bird := Bird.new()
		bird.height_fn = _height
		bird.center = lake if i % 2 == 0 else Vector3(candi.x, 0, candi.y)
		add_child(bird)
		bird.build()
		bird.respawn()
		_animals.append(bird)
	for i in eagle_count:
		var eagle := Bird.new()
		eagle.eagle = true
		eagle.height_fn = _height
		eagle.center = Vector3(camp.x, 0, camp.y)
		add_child(eagle)
		eagle.build()
		eagle.scale = Vector3.ONE * 1.8
		eagle.respawn()
		_animals.append(eagle)

	# empat kawanan ikan di sisi pantai (ujung jalan raya danau)
	var beach := Land.point("LAKE_BEACH", lake_xz + Vector2(lake_radius, 0))
	var toward := (beach - lake_xz).normalized()
	if toward == Vector2.ZERO:
		toward = Vector2.RIGHT
	var angles := [-0.55, -0.15, 0.2, 0.6]
	var dists := [0.6, 0.45, 0.68, 0.5]
	for s in 4:
		var q: Vector2 = lake_xz + toward.rotated(angles[s]) * lake_radius * float(dists[s])
		_anchors.append(Vector3(q.x, surface + 0.18, q.y))
		_schools.append([])
	for i in clampi(fish_count, 0, 36):
		var f := Fish.new()
		f.school = i % 4
		f.lake = lake
		f.lake_radius = lake_radius
		f.anchor = _anchors[f.school]
		add_child(f)
		f.build()
		f.respawn()
		_fish.append(f)
		_schools[f.school].append(f)
	_assign_herds()
	_apply_view_ranges()
	v6_10_refresh()

func _apply_view_ranges() -> void:
	for n in _animals + _fish:
		var view := VIEW_FISH
		if n is Bird:
			view = VIEW_BIRD
		elif n is Beast:
			view = VIEW_LARGE if n.fauna_id in ["camel", "elephant", "giraffe"] else VIEW_BEAST
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).visibility_range_end = view

func _spawn_band(id: String, count: int, center: Vector2, roam: float) -> void:
	var home := Land.safe(center)
	var band: Dictionary = {}
	for i in count:
		var b: Beast = Camel.new() if id == "camel" else Beast.new()
		b.height_fn = _height
		b.home = home
		b.roam = roam
		b.band = band
		# formasi spiral supaya tidak bertumpuk
		b.slot = Vector2.from_angle(i * 2.4) * (3.0 + 2.6 * i)
		add_child(b)
		b.build(id)
		b.respawn()
		_animals.append(b)

func _assign_herds() -> void:
	var herds: Dictionary = {}
	for n in _animals:
		var key: String
		if n is Bird:
			key = "bird%s%s" % [n.eagle, n.center]
		else:
			key = "%s%s" % [n.fauna_id, n.home]
		if not herds.has(key):
			herds[key] = []
		herds[key].append(n)
		n.herd = herds[key]

## Ledakan payload: satwa, burung, dan ikan dalam radius. Mengembalikan jumlahnya.
func trigger_blast_in_radius(blast_origin: Vector3, radius: float, force: float = 18.0, damage: float = 100.0) -> int:
	var count := 0
	for n in _animals + _fish:
		if n.is_destroyed:
			continue
		var d: float = n.global_position.distance_to(blast_origin)
		if d > radius * 2.0:
			continue
		if d > radius:
			n.panic(blast_origin, 6.0)
			continue
		var falloff := 1.0 - 0.6 * d / maxf(radius, 0.1)
		if n.blast(blast_origin, force * falloff, damage * falloff):
			count += 1
	return count

var _scan_acc: float = 0.0

var _v39_cam: Camera3D

func _v39_camera() -> Camera3D:
	if not is_instance_valid(_v39_cam) or not _v39_cam.current:
		_v39_cam = get_viewport().get_camera_3d()
	return _v39_cam

var _v39_hidden: Dictionary = {}
var _v39_frame := 0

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
	var split := _animals.size()
	var count := split + _fish.size()
	_v39_frame += 1
	var water_far := false
	if cam != null and not _fish.is_empty():
		var lake: Vector3 = _fish[0].lake
		water_far = Vector2(cp.x - lake.x, cp.z - lake.z).length() > float(_fish[0].lake_radius) + 125.0
	for i in count:
		var n = _animals[i] if i < split else _fish[i - split]
		if n.is_destroyed:
			if _v39_hidden.erase(n):
				n.visible = true
			if not n.is_physics_processing():
				n.set_physics_process(true)
			continue
		if n.is_physics_processing():
			n.set_physics_process(false)
		if cam != null and (n is Beast or n is Fish):
			var rel: Vector3 = n.global_position - cp
			n.near_pov = rel.length_squared() < 2500.0 and fwd.dot(rel) > 0.0
		if cam != null:
			var off: Vector3 = n.global_position - cp
			var d2 := off.length_squared()
			var dot := fwd.dot(off)
			if (i >= split and water_far) or d2 > 125.0 * 125.0 or (d2 > 25.0 * 25.0 and dot < 0.0):
				_v39_hidden[n] = true
				n.visible = false
				_glide_acc.erase(n)
				continue
			if _v39_hidden.erase(n):
				n.visible = true
			# ikan digerakkan _boids, jadi tidak memakai jatah round-robin
			if i < split and d2 > 25.0 * 25.0 and (d2 > 55.0 * 55.0 or dot < 0.25 * sqrt(d2)):
				var acc: float = minf(_glide_acc.get(n, 0.0) + delta, 0.5)
				if (_v39_frame + i) % 6 == 0:
					n._physics_process(acc)
					acc = 0.0
				_glide_acc[n] = acc
				continue
		n._physics_process(delta)
	_v6_shadows(cp, cam != null)

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_v40_tick(delta)
	VehicleActor.perf_ms("wild", t0)

func _v40_tick(delta: float) -> void:
	_v39_step(delta)
	_scan_acc += delta
	if _scan_acc < 0.27:
		return
	var step := _scan_acc
	_scan_acc = 0.0
	_scan_step(step)


func _scan_step(delta: float) -> void:
	var drone := _drone_cache.fetch(self)
	var cam := _v39_camera()
	_scan += delta
	if _scan >= 0.25:
		_scan = 0.0
		var focus: Node3D = drone if drone else cam
		if focus:
			var p := focus.global_position
			for n in _animals:
				var d: float = n.global_position.distance_to(p)
				# di belakang kamera hanya tick yang diturunkan; mesh tetap tampil
				n.far = d > FAR_DISTANCE or _behind(cam, n.global_position)
				n.set_physics_process(n.is_destroyed)
				if drone and d < 25.0:
					n.panic(p, 4.0)
	_boids(delta, drone)

func _behind(cam: Camera3D, pos: Vector3) -> bool:
	if not cam:
		return false
	var to := pos - cam.global_position
	if to.length_squared() < 1600.0:
		return false
	return to.normalized().dot(-cam.global_transform.basis.z) < -0.2

func _boids(delta: float, drone: Node3D) -> void:
	_fish_acc += delta
	if _fish_acc < 1.0 / 30.0:
		return
	var step := minf(_fish_acc, 0.1)
	_fish_acc = 0.0
	for s in _schools.size():
		var anchor := _anchors[s]
		if drone and drone.global_position.distance_squared_to(anchor) > (FISH_SLEEP_DISTANCE * FISH_SLEEP_DISTANCE):
			continue
		var school: Array = _schools[s]
		for f in school:
			if f.is_destroyed or not f.visible:
				continue
			var sep := Vector3.ZERO
			var ali := Vector3.ZERO
			var coh := Vector3.ZERO
			var count := 0
			for o in school:
				if o == f or o.is_destroyed:
					continue
				var off: Vector3 = f.position - o.position
				var d2 := off.length_squared()
				if d2 > 100.0:
					continue
				count += 1
				ali += o.swim
				coh += o.position
				if d2 < 4.0:
					sep += off / maxf(d2, 0.05)
			var acc: Vector3 = sep * 2.0
			if count > 0:
				acc += (ali / count - f.swim) * 0.8 + (coh / count - f.position) * 0.35
			var from_anchor: Vector3 = f.position - anchor
			from_anchor.y = 0.0
			if from_anchor.length() > 22.0:
				acc -= from_anchor.normalized() * 4.0
			if drone and f.position.distance_squared_to(drone.global_position) < (8.0 * 8.0):
				acc += (f.position - drone.global_position).normalized() * 8.0
			acc += Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
			acc.y = 0.0
			f.swim = (f.swim + acc * step).limit_length(4.0)
			f.swim.y = 0.0
			if f.swim.length() < 1.2:
				f.swim = f.swim.normalized() * 1.2
			f.position += f.swim * step
			f.phase += step * f.swim.length() * 5.0
			f.position.y = anchor.y + sin(f.phase * 0.25) * 0.08
			if absf(f.swim.x) + absf(f.swim.z) > 0.01:
				f.rotation.y = atan2(-f.swim.x, -f.swim.z)
			f.tail.rotation.y = sin(f.phase) * 0.6
			f.rotation.z = sin(f.phase * 0.5) * 0.12 if f.near_pov else 0.0

var _v6_blobs: MultiMeshInstance3D

func v6_10_refresh() -> void:
	_v6_blobs = Life.blobs(self, _animals.size())

func _v6_shadows(cp: Vector3, has_cam: bool) -> void:
	var sizes: Dictionary = {"elephant": Vector2(3.6, 5.0), "giraffe": Vector2(2.0, 3.0), "camel": Vector2(1.8, 3.2), "rabbit": Vector2(1.0, 1.4), "cat": Vector2(1.0, 1.8), "snake": Vector2(0.9, 4.0)}
	for i in _animals.size():
		if not (_animals[i] is Beast):
			continue
		var n: Beast = _animals[i]
		var size_xz: Vector2 = Vector2.ZERO
		if has_cam and n.visible and not n.is_destroyed and n.position.distance_squared_to(cp) < 4900.0:
			size_xz = sizes.get(n.fauna_id, Vector2(1.4, 2.6))
		Life.put(_v6_blobs, i, Vector3(n.position.x, n.ground_y, n.position.z), size_xz, n.rotation.y)

func reset_all() -> void:
	for n in _animals + _fish:
		n.revive()
