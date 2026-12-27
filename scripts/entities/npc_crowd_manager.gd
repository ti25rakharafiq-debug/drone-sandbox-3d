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

	func build() -> void:
		entity_type = "npc"
		points = 50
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

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for n in _npcs:
		n.queue_free()
	_npcs.clear()
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var segments := _segments(world_data)
	for i in npc_count:
		var p := Pedestrian.new()
		p.height_fn = h
		p.segments = segments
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
