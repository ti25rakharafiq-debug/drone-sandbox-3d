class_name WildlifeFishManager
extends Node3D

const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const FAR_DISTANCE := 240.0
const FAR_INTERVAL := 0.28
const FISH_SLEEP_DISTANCE := 260.0
const SLEEP_DISTANCE := 260.0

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
			Kit.fx("spawn_smoke_puff", [get_parent(), global_position, puff])
		return down

	func revive() -> void:
		visible = true
		air_time = 0.0
		set_physics_process(true)
		super()

	## Anggota kawanan yang masih hidup, atau null.
	func mate() -> Node3D:
		for other in herd:
			if other != self and is_instance_valid(other) and not other.is_destroyed:
				return other
		return null

class Beast extends Animal:
	var area := Rect2()
	var goal := Vector3.ZERO
	var legs: Array[Node3D] = []
	var phase := 0.0
	var deer := true
	var far := false
	var lod_acc := 0.0

	func build(is_deer: bool) -> void:
		deer = is_deer
		points = 80 if deer else 70
		kill_damage = 8.0
		respawn_delay = 12.0
		var coat := Color(0.55, 0.34, 0.17) if deer else Color(0.22, 0.17, 0.14)
		var h := 0.95 if deer else 0.55
		Kit.box(self, Vector3(0.6, 0.6, 1.3), Vector3(0, h + 0.2, 0), coat)
		var head_y := h + (0.85 if deer else 0.3)
		Kit.box(self, Vector3(0.34, 0.34, 0.5), Vector3(0, head_y, -0.8), coat)
		for sx in [-0.14, 0.14]:
			Kit.box(self, Vector3(0.08, 0.2, 0.05), Vector3(sx, head_y + 0.24, -0.7), coat)
			if deer:
				var horn := Color(0.85, 0.78, 0.62)
				Kit.box(self, Vector3(0.06, 0.55, 0.06), Vector3(sx * 1.6, head_y + 0.45, -0.75), horn).rotation.z = -sx * 2.0
				Kit.box(self, Vector3(0.3, 0.05, 0.05), Vector3(sx * 2.6, head_y + 0.55, -0.75), horn)
			else:
				Kit.box(self, Vector3(0.05, 0.05, 0.2), Vector3(sx, head_y - 0.12, -1.1), Color.IVORY)
		for sx in [-0.2, 0.2]:
			for sz in [-0.45, 0.45]:
				var leg := Kit.pivot(self, Vector3(sx, h, sz))
				Kit.box(leg, Vector3(0.14, h, 0.14), Vector3(0, -h * 0.5, 0), coat.darkened(0.3))
				legs.append(leg)
		Kit.shape(self, Vector3(0.8, h + 0.8, 1.8), Vector3(0, (h + 0.8) * 0.5, -0.1))

	func _random_point() -> Vector3:
		return Vector3(randf_range(area.position.x, area.end.x), 0, randf_range(area.position.y, area.end.y))

	func respawn() -> void:
		goal = _random_point()
		var p := _random_point()
		var friend := mate()
		if friend:
			p = friend.position + Vector3(randf_range(-6, 6), 0, randf_range(-6, 6))
			p.x = clampf(p.x, area.position.x, area.end.x)
			p.z = clampf(p.z, area.position.y, area.end.y)
		position = Vector3(p.x, Kit.ground(height_fn, p.x, p.z), p.z)

	func alive_update(delta: float) -> void:
		var step := delta
		if far:
			lod_acc += delta
			if lod_acc < FAR_INTERVAL:
				return
			step = lod_acc
		lod_acc = 0.0
		var run := panic_time > 0.0
		var to := goal - position
		if run:
			to = position - threat
		to.y = 0.0
		if not run and to.length() < 2.0:
			goal = _random_point()
			return
		var dir := to.normalized()
		var v := 9.0 if run else 1.4
		position += dir * v * step
		position.x = clampf(position.x, area.position.x, area.end.x)
		position.z = clampf(position.z, area.position.y, area.end.y)
		position.y = Kit.ground(height_fn, position.x, position.z)
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(step * 6.0, 1.0))
		phase += step * v * 3.0
		if far:
			return
		for i in legs.size():
			legs[i].rotation.x = sin(phase + (PI if i == 1 or i == 2 else 0.0)) * 0.5

class Camel extends Beast:
	func build_camel() -> void:
		points = 90
		kill_damage = 10.0
		respawn_delay = 12.0
		var coat := Color(0.66, 0.47, 0.24)
		Kit.box(self, Vector3(0.8, 0.8, 1.9), Vector3(0, 1.6, 0), coat)
		Kit.ball(self, 0.42, Vector3(0, 2.1, 0.1), coat)
		Kit.box(self, Vector3(0.28, 1.0, 0.28), Vector3(0, 2.2, -1.0), coat).rotation.x = -0.35
		Kit.box(self, Vector3(0.34, 0.34, 0.65), Vector3(0, 2.7, -1.35), coat)
		for sx in [-0.28, 0.28]:
			for sz in [-0.7, 0.7]:
				var leg := Kit.pivot(self, Vector3(sx, 1.25, sz))
				Kit.box(leg, Vector3(0.18, 1.25, 0.18), Vector3(0, -0.62, 0), coat.darkened(0.25))
				legs.append(leg)
		Kit.shape(self, Vector3(1.0, 2.9, 2.6), Vector3(0, 1.45, -0.2))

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

	func build() -> void:
		points = 100 if eagle else 60
		kill_damage = 1.0
		respawn_delay = 12.0
		puff = Color(0.85, 0.82, 0.76, 0.8)
		var feather := Color(0.15, 0.13, 0.12) if randf() < 0.6 else Color(0.9, 0.9, 0.92)
		if eagle:
			feather = Color(0.32, 0.18, 0.08)
		Kit.box(self, Vector3(0.25, 0.22, 0.8), Vector3.ZERO, feather)
		Kit.box(self, Vector3(0.1, 0.08, 0.2), Vector3(0, 0.02, -0.48), Color.ORANGE)
		for side in [-1.0, 1.0]:
			var w := Kit.pivot(self, Vector3(side * 0.12, 0.05, 0))
			Kit.box(w, Vector3(0.95, 0.04, 0.35), Vector3(side * 0.48, 0, 0), feather)
			wings.append(w)
		Kit.shape(self, Vector3(2.0, 0.6, 1.0), Vector3.ZERO)

	func respawn() -> void:
		radius = randf_range(50.0, 130.0) if eagle else randf_range(20.0, 70.0)
		angle = randf() * TAU
		speed = randf_range(7.0, 12.0)
		# ketinggian relatif terhadap terrain supaya tidak menembus bukit
		center.y = Kit.ground(height_fn, center.x, center.z) + randf_range(40.0, 105.0)
		_orbit()

	func _orbit() -> void:
		position = center + Vector3(cos(angle) * radius, sin(angle * 2.0) * 4.0, sin(angle) * radius)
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
	var swim := Vector3.ZERO
	var tail: Node3D
	var phase := 0.0

	func build() -> void:
		points = 20
		kill_damage = 1.0
		respawn_delay = 6.0
		var colors := [Color(1.0, 0.45, 0.05), Color(0.82, 0.86, 0.9), Color(0.1, 0.45, 1.0)]
		var c: Color = colors[randi() % colors.size()]
		Kit.box(self, Vector3(0.18, 0.3, 0.7), Vector3.ZERO, c, true)
		tail = Kit.pivot(self, Vector3(0, 0, 0.35))
		Kit.box(tail, Vector3(0.05, 0.34, 0.28), Vector3(0, 0, 0.14), c, true)
		Kit.shape(self, Vector3(0.4, 0.45, 1.0), Vector3(0, 0, 0.1))
		phase = randf() * TAU

	func respawn() -> void:
		var a := randf() * TAU
		var r := sqrt(randf()) * lake_radius * 0.6
		position = lake + Vector3(cos(a) * r, -randf_range(0.8, 4.5), sin(a) * r)
		swim = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized() * 2.0

	func _physics_process(delta: float) -> void:
		if not is_destroyed:
			panic_time = maxf(panic_time - delta, 0.0)
			return
		# ikan mati mengapung ke permukaan
		timer -= delta
		position.y = move_toward(position.y, lake.y - 0.15, delta * 1.5)
		rotation.z = move_toward(rotation.z, PI, delta * 4.0)
		if timer <= 0.0:
			revive()

@export var beast_count := 18
@export var bird_count := 14
@export var fish_count := 30
@export var camel_count := 6
@export var eagle_count := 4

var _animals: Array = []
var _fish: Array = []
var _scan := 0.0
var _lake := Vector3.ZERO
var _drone_cache := Kit.DroneCache.new()

func _init() -> void:
	add_to_group("wildlife_manager")
	add_to_group("wildlife_fish_manager")

## Titik-titik BiomeLayout dengan bobot bioma tertentu (grid 120 m, diacak).
func _biome_spots(key: String) -> Array:
	var out: Array = []
	var half := float(Kit.layout_const("HALF_EXTENT", 0.0))
	var x := -half + 60.0
	while x < half:
		var z := -half + 60.0
		while z < half:
			if Kit.layout_weight(x, z, key) > 0.55:
				out.append(Vector2(x, z))
			z += 120.0
		x += 120.0
	out.shuffle()
	return out

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for n in _animals + _fish:
		n.queue_free()
	_animals.clear()
	_fish.clear()
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var forest := _forest_rect(world_data.get("forest_bounds"))
	var spots := _biome_spots("forest")
	if not spots.is_empty() and not world_data.has("forest_bounds"):
		forest = Rect2(spots[0] - Vector2(150, 150), Vector2(300, 300))
	var info: Dictionary = world_data.get("lake_info", {})
	var c: Variant = info.get("center", Kit.layout_const("LAKE_CENTER", Vector3(-480, 0, 320)))
	var surface := float(info.get("surface_y", 0.0))
	var lake := Vector3(c.x, surface, c.y if c is Vector2 else c.z)
	var lake_radius := float(info.get("radius", Kit.layout_const("LAKE_RADIUS", 170.0)))
	_lake = lake

	for i in beast_count:
		var b := Beast.new()
		b.height_fn = h
		# separuh berkumpul di sekitar spawn hutan agar mudah ditemukan
		var near := Rect2(-580, -540, 300, 300).intersection(forest)
		b.area = near if i % 2 == 0 and near.has_area() else forest
		if spots.size() >= 4:
			# empat kawanan tersebar di hutan BiomeLayout
			var home: Vector2 = spots[i % 4]
			b.area = Rect2(home - Vector2(60, 60), Vector2(120, 120))
		add_child(b)
		b.build(i % 3 != 0)
		b.respawn()
		_animals.append(b)
	for i in bird_count:
		var bird := Bird.new()
		bird.height_fn = h
		bird.center = lake if i % 2 == 0 else Vector3(forest.get_center().x, 0, forest.get_center().y)
		add_child(bird)
		bird.build()
		bird.respawn()
		_animals.append(bird)
	var desert := Rect2(320, -760, 460, 460)
	var layout_desert: Variant = Kit.layout_const("DESERT_RECT", desert)
	if layout_desert is Rect2:
		desert = layout_desert.abs()
	if world_data.get("desert_bounds") is Rect2:
		desert = world_data["desert_bounds"].abs()
	for i in camel_count:
		var camel := Camel.new()
		camel.height_fn = h
		camel.area = desert
		add_child(camel)
		camel.build_camel()
		camel.respawn()
		_animals.append(camel)
	for i in eagle_count:
		var eagle := Bird.new()
		eagle.eagle = true
		eagle.height_fn = h
		eagle.center = Vector3(desert.get_center().x, 0, desert.get_center().y)
		add_child(eagle)
		eagle.build()
		eagle.scale = Vector3.ONE * 1.8
		eagle.respawn()
		_animals.append(eagle)
	for i in fish_count:
		var f := Fish.new()
		f.lake = lake
		f.lake_radius = lake_radius
		add_child(f)
		f.build()
		f.respawn()
		_fish.append(f)
	_assign_herds()

func _assign_herds() -> void:
	var herds: Dictionary = {}
	for n in _animals:
		var key: String
		if n is Bird:
			key = "bird%s%s" % [n.eagle, n.center]
		else:
			key = "beast%s%s" % [n is Camel, n.area]
		if not herds.has(key):
			herds[key] = []
		herds[key].append(n)
		n.herd = herds[key]

## Ledakan payload: satwa, burung, dan ikan dalam radius. Mengembalikan jumlahnya.
func trigger_blast_in_radius(blast_origin: Vector3, radius: float, force: float = 18.0, damage: float = 100.0) -> int:
	var count := 0
	for n in _animals + _fish:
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

func _forest_rect(data: Variant) -> Rect2:
	var fallback := Rect2(-980, -980, 660, 660)
	if data is Rect2:
		return data.abs()
	if data is AABB:
		return Rect2(data.position.x, data.position.z, data.size.x, data.size.z).abs()
	if data is Dictionary and data.has_all(["min_x", "max_x", "min_z", "max_z"]):
		return Rect2(data["min_x"], data["min_z"], data["max_x"] - data["min_x"], data["max_z"] - data["min_z"]).abs()
	return fallback

func _physics_process(delta: float) -> void:
	var drone := _drone_cache.fetch(self)
	_scan += delta
	if _scan >= 0.25:
		_scan = 0.0
		if drone:
			var p := drone.global_position
			for n in _animals:
				var d: float = n.global_position.distance_to(p)
				n.far = d > FAR_DISTANCE
				# tidur penuh bila jauh; yang sedang terpental tetap diproses
				n.set_physics_process(n.is_destroyed or d <= SLEEP_DISTANCE)
				if d < 25.0:
					n.panic(p, 4.0)
		else:
			for n in _animals:
				n.far = false
				n.set_physics_process(true)
	if drone:
		var to_lake := drone.global_position - _lake
		to_lake.y = 0.0
		if to_lake.length_squared() > FISH_SLEEP_DISTANCE * FISH_SLEEP_DISTANCE:
			return
	_boids(delta, drone)

func _boids(delta: float, drone: Node3D) -> void:
	for f in _fish:
		if f.is_destroyed:
			continue
		var sep := Vector3.ZERO
		var ali := Vector3.ZERO
		var coh := Vector3.ZERO
		var count := 0
		for o in _fish:
			if o == f or o.is_destroyed:
				continue
			var off: Vector3 = f.position - o.position
			var d2 := off.length_squared()
			if d2 > 36.0:
				continue
			count += 1
			ali += o.swim
			coh += o.position
			if d2 < 1.5:
				sep += off / maxf(d2, 0.05)
		var acc: Vector3 = sep * 2.0
		if count > 0:
			acc += (ali / count - f.swim) * 0.8 + (coh / count - f.position) * 0.35
		var from_center: Vector3 = f.position - f.lake
		var flat := Vector3(from_center.x, 0, from_center.z)
		if flat.length() > f.lake_radius * 0.8:
			acc -= flat.normalized() * 4.0
		if drone and f.position.distance_to(drone.global_position) < 8.0:
			acc += (f.position - drone.global_position).normalized() * 8.0
		acc += Vector3(randf_range(-1, 1), randf_range(-0.3, 0.3), randf_range(-1, 1))
		f.swim = (f.swim + acc * delta).limit_length(4.0)
		if f.swim.length() < 1.2:
			f.swim = f.swim.normalized() * 1.2
		f.position += f.swim * delta
		f.position.y = clampf(f.position.y, f.lake.y - 4.5, f.lake.y - 0.8)
		if absf(f.swim.x) + absf(f.swim.z) > 0.01:
			f.rotation.y = atan2(-f.swim.x, -f.swim.z)
		f.phase += delta * f.swim.length() * 5.0
		f.tail.rotation.y = sin(f.phase) * 0.6

func reset_all() -> void:
	for n in _animals + _fish:
		n.revive()
