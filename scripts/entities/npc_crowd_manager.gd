class_name NpcCrowdManager
extends Node3D

const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const FALLBACK := [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const FAR_DISTANCE := 180.0
const FAR_INTERVAL := 0.25
const NPC_VIEW_RANGE := 200.0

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

	func build() -> void:
		entity_type = "npc"
		points = 50
		respawn_delay = 10.0
		var shirt := Color.from_hsv(randf(), 0.75, 0.9)
		var pants := Color.from_hsv(randf(), 0.4, 0.35)
		var skin := Color(0.85, 0.65, 0.48).darkened(randf() * 0.4)
		Kit.box(self, Vector3(0.45, 0.65, 0.28), Vector3(0, 1.15, 0), shirt)
		Kit.ball(self, 0.19, Vector3(0, 1.68, 0), skin)
		# urutan: kaki kiri, kaki kanan, lengan kiri, lengan kanan
		for sx in [-0.12, 0.12]:
			var leg := Kit.pivot(self, Vector3(sx, 0.82, 0))
			Kit.box(leg, Vector3(0.17, 0.8, 0.2), Vector3(0, -0.4, 0), pants)
			limbs.append(leg)
		for sx in [-0.31, 0.31]:
			var arm := Kit.pivot(self, Vector3(sx, 1.43, 0))
			Kit.box(arm, Vector3(0.12, 0.65, 0.14), Vector3(0, -0.3, 0), shirt)
			limbs.append(arm)
		Kit.shape(self, Vector3(0.6, 1.85, 0.45), Vector3(0, 0.93, 0))

	func respawn() -> void:
		var s: Array = segments[randi() % segments.size()]
		a = s[0]
		b = s[1]
		t = randf()
		way = 1.0 if randf() < 0.5 else -1.0
		speed = randf_range(1.1, 2.0)
		lod_t = randf() * FAR_INTERVAL
		_place(a.lerp(b, t))

	func revive() -> void:
		landed = false
		down_time = 0.0
		scale = Vector3.ONE
		visible = true
		set_fade(0.0)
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
			var g := Kit.ground(height_fn, position.x, position.z) + 0.18
			if position.y <= g and vel.y < 0.0:
				position.y = g
				landed = true
				rotation = Vector3(PI / 2.0 if randf() < 0.5 else -PI / 2.0, rotation.y, 0.0)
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

	func alive_update(delta: float) -> void:
		var length := maxf(a.distance_to(b), 0.1)
		var run := panic_time > 0.0
		if run:
			# lari menjauhi ancaman sepanjang trotoar
			way = 1.0 if (b - a).dot(position - threat) >= 0.0 else -1.0
		var v := 5.5 if run else speed
		t += way * v * delta / length
		if t >= 1.0 or t <= 0.0:
			t = clampf(t, 0.0, 1.0)
			way = -way
		var p := a.lerp(b, t)
		var dir := (b - a) * way
		rotation.y = atan2(-dir.x, -dir.z)
		phase += delta * v * 4.0
		if far:
			# posisi XZ tetap tiap tick; tinggi tanah & tungkai ~4 Hz
			position.x = p.x
			position.z = p.z
			lod_t -= delta
			if lod_t > 0.0:
				return
			lod_t = FAR_INTERVAL
		_place(p)
		var swing := sin(phase) * (1.0 if run else 0.55)
		limbs[0].rotation.x = swing
		limbs[1].rotation.x = -swing
		limbs[2].rotation.x = -swing
		limbs[3].rotation.x = swing

@export var npc_count := 40

var _npcs: Array = []
var _scan := 0.0
var _drone_prev := Vector3.ZERO
var _drone_cache := Kit.DroneCache.new()

func _init() -> void:
	add_to_group("npc_crowd_manager")

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for n in _npcs:
		n.queue_free()
	_npcs.clear()
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var segments := _segments(world_data)
	var suburbs := _suburb_segments()
	var shore := _lake_segments(world_data)
	for i in npc_count:
		var p := Pedestrian.new()
		p.height_fn = h
		p.segments = segments
		# dari tiap 10 NPC: 2 di pinggiran kota, 1 di tepi danau
		if (i % 10 == 3 or i % 10 == 7) and not suburbs.is_empty():
			p.segments = suburbs
		elif i % 10 == 9 and not shore.is_empty():
			p.segments = shore
		add_child(p)
		p.build()
		for mi in p.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).visibility_range_end = NPC_VIEW_RANGE
		p.respawn()
		_npcs.append(p)

func _to_v3(v: Variant) -> Vector3:
	if v is Vector2:
		return Vector3(v.x, 0, v.y)
	return v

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

## Jalur pendek di permukiman pinggiran (hanya bila BiomeLayout tersedia).
func _suburb_segments() -> Array:
	var out: Array = []
	var mid := float(Kit.layout_const("CITY_MID_RADIUS", 380.0))
	var edge := float(Kit.layout_const("SUBURB_RADIUS", 590.0))
	for i in 160:
		if out.size() >= 24:
			break
		var a := randf() * TAU
		var p := Vector3(cos(a), 0, sin(a)) * randf_range(mid, edge)
		var side := Vector3(-sin(a), 0, cos(a)) * 14.0
		var ok := true
		for q: Vector3 in [p - side, p, p + side]:
			if Kit.layout_weight(q.x, q.z, "suburb") < 0.4 or Kit.layout_weight(q.x, q.z, "lake") > 0.05:
				ok = false
		if ok:
			out.append([p - side, p + side])
	return out

## Jalur setapak melingkar di tepi danau.
func _lake_segments(world_data: Dictionary) -> Array:
	var info: Dictionary = world_data.get("lake_info", {})
	var c: Variant = info.get("center", Kit.layout_const("LAKE_CENTER", null))
	if c == null:
		return []
	var center := _to_v3(c)
	center.y = 0.0
	var r := float(info.get("radius", Kit.layout_const("LAKE_RADIUS", 170.0))) + 9.0
	var out: Array = []
	for i in 16:
		var a := TAU * i / 16.0
		var b := TAU * (i + 1) / 16.0
		out.append([center + Vector3(cos(a), 0, sin(a)) * r, center + Vector3(cos(b), 0, sin(b)) * r])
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
	notify_explosion(blast_origin, radius * 2.0)
	return count

## Panggil saat ada ledakan supaya warga sekitar panik.
func notify_explosion(pos: Vector3, radius: float = 25.0) -> void:
	for n in _npcs:
		if n.global_position.distance_to(pos) < radius:
			n.panic(pos, 6.0)

func _physics_process(delta: float) -> void:
	_scan += delta
	if _scan < 0.2:
		return
	var drone := _drone_cache.fetch(self)
	if drone:
		var pos := drone.global_position
		var speed := pos.distance_to(_drone_prev) / _scan
		_drone_prev = pos
		for n in _npcs:
			var d: float = n.global_position.distance_to(pos)
			n.far = d > FAR_DISTANCE
			if d < 9.0 or (d < 18.0 and speed > 15.0):
				n.panic(pos, 3.0)
	else:
		for n in _npcs:
			n.far = false
	_scan = 0.0

func reset_all() -> void:
	for n in _npcs:
		n.revive()
