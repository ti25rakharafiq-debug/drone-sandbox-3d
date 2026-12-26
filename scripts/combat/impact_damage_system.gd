class_name ImpactDamageSystem
extends Node
## Damage AoE dan penempatan target.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Tank = preload("res://scripts/combat/tank_actor.gd")
const Building = preload("res://scripts/combat/destructible_building.gd")
const Kit = preload("res://scripts/entities/vehicle_actor.gd")

const ROADS := [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const PARK := Vector2(40, 40)
const MIL_BOUNDS := Rect2(300, 160, 360, 360)
const MAX_TANKS := 8


func _ready() -> void:
	add_to_group("impact_damage_system")


func trigger_explosion(parent: Node, pos: Vector3, radius: float, max_damage: float, source_type: String = "warhead") -> Dictionary:
	var summary := {"hits": 0, "destroyed": 0, "targets": []}
	if parent == null or not parent.is_inside_tree() or radius <= 0.0:
		return summary

	if source_type == "smoke_pod":
		for i in 6:
			var off := Vector3(randf_range(-1.5, 1.5), randf_range(0.0, 1.0), randf_range(-1.5, 1.5))
			FX.spawn_smoke_puff(parent, pos + off, Color(0.85, 0.3, 0.85, 0.8))
	else:
		FX.spawn(parent, pos, radius)

	for node in parent.get_tree().get_nodes_in_group("damageable"):
		var target := node as Node3D
		if target == null or not target.has_method("apply_drone_impact"):
			continue
		var dist := pos.distance_to(target.global_position)
		if target.has_method("get_blast_distance"):
			dist = target.call("get_blast_distance", pos)
		if dist >= radius:
			continue
		var damage := max_damage * pow(1.0 - dist / radius, 1.5)
		var dir := (target.global_position - pos).normalized()
		var result: Dictionary = target.call("apply_drone_impact", damage, pos, dir * damage * 0.1, source_type)
		if not result.get("hit", false):
			continue
		summary["hits"] += 1
		summary["targets"].append({"node": target, "damage": damage, "result": result})
		if result.get("destroyed", false):
			summary["destroyed"] += 1
			_record_kill(str(result.get("entity_type", "unknown")), int(result.get("points", 0)), target.global_position, source_type)
	return summary


# Menyesuaikan dengan signature GameState.record_kill berdasarkan nama/tipe parameter
func _record_kill(entity_type: String, points: int, pos: Vector3, source_type: String) -> void:
	var gs := get_tree().root.get_node_or_null("GameState")
	if gs == null or not gs.has_method("record_kill"):
		return
	for info in gs.get_method_list():
		if info["name"] != "record_kill":
			continue
		var args: Array = []
		for a in info["args"]:
			var n: String = str(a["name"]).to_lower()
			var t: int = a["type"]
			if "point" in n or "score" in n:
				args.append(points)
			elif "source" in n or "weapon" in n:
				args.append(source_type)
			elif "pos" in n or t == TYPE_VECTOR3:
				args.append(pos)
			elif t == TYPE_INT or t == TYPE_FLOAT:
				args.append(points)
			else:
				args.append(entity_type)
		gs.callv("record_kill", args)
		return


func spawn_destructible_targets(world_root: Node3D, world_data: Dictionary, height_fn: Callable = Callable()) -> Dictionary:
	var tanks: Array = []
	var buildings: Array = []

	var base := MIL_BOUNDS
	if world_data.get("military_bounds") is Rect2:
		base = world_data["military_bounds"].abs()

	for route in _tank_routes(world_data, base, height_fn):
		var tank := Tank.new()
		tank.name = "Tank_%d" % tanks.size()
		world_root.add_child(tank)
		tank.setup(route, height_fn)
		tanks.append(tank)

	var city: Array = []
	for p: Vector3 in _spots(world_data, ["city_spots"], []):
		if _is_safe_city_spot(p, city):
			city.append(p)
	if city.is_empty():
		for c: Vector2 in [Vector2(-40, -40), Vector2(40, -40), Vector2(-40, 40), Vector2(-120, -40),
				Vector2(120, -40), Vector2(-120, 40), Vector2(120, 40), Vector2(-40, -120),
				Vector2(40, -120), Vector2(-40, 120), Vector2(40, 120), Vector2(-120, -120)]:
			city.append(Vector3(c.x, 2.0, c.y))

	var colors := [Color(0.66, 0.62, 0.55), Color(0.55, 0.3, 0.24), Color(0.45, 0.52, 0.6), Color(0.72, 0.7, 0.66)]
	var city_count := mini(city.size(), 12)
	for i in city_count:
		var sz := Vector3(randf_range(7, 11), randf_range(7, 18), randf_range(7, 11))
		buildings.append(_place_building(world_root, city[i], sz, "office", colors[i % colors.size()], height_fn))

	# menara & bunker di dalam base: di luar jalur truk, rute tank, dan gerbang barat
	var mil_spots := [Vector2(0.11, 0.11), Vector2(0.89, 0.89), Vector2(0.89, 0.11), Vector2(0.11, 0.89),
			Vector2(0.5, 0.11), Vector2(0.5, 0.89), Vector2(0.3, 0.11), Vector2(0.89, 0.5)]
	var mil_count := mini(clampi(city_count + 4, 12, 16) - city_count, mil_spots.size())
	for i in mil_count:
		var frac: Vector2 = mil_spots[i]
		var at := base.position + base.size * frac
		var c := Vector3(at.x, 4.0, at.y)
		if i % 2 == 0:
			buildings.append(_place_building(world_root, c, Vector3(4.5, 14, 4.5), "tower", Color(0.38, 0.4, 0.3), height_fn))
		else:
			buildings.append(_place_building(world_root, c, Vector3(9, 3.5, 7), "bunker", Color(0.42, 0.43, 0.38), height_fn))
	return {"tanks": tanks, "buildings": buildings}


func _tank_routes(world_data: Dictionary, base: Rect2, height_fn: Callable) -> Array:
	var routes: Array = []
	var raw: Variant = world_data.get("tank_patrol_routes", [])
	if raw is Array:
		for r in raw:
			if not (r is Array or r is PackedVector3Array):
				continue
			var route: Array = []
			for p in r:
				if p is Vector3:
					route.append(_ground(p, height_fn))
			if route.size() >= 2 and routes.size() < MAX_TANKS:
				routes.append(route)
	if not routes.is_empty():
		return routes
	# cadangan: 5 tank di base militer, 2 di hutan
	var centers: Array = []
	for f: Vector2 in [Vector2(0.28, 0.3), Vector2(0.5, 0.3), Vector2(0.72, 0.3), Vector2(0.36, 0.67), Vector2(0.64, 0.67)]:
		var at := base.position + base.size * f
		centers.append(Vector3(at.x, 4.0, at.y))
	centers.append(Vector3(-430, 0, -390))
	centers.append(Vector3(-385, 0, -430))
	for c: Vector3 in centers:
		var route: Array = []
		for off: Vector3 in [Vector3(-18, 0, -14), Vector3(18, 0, -14), Vector3(18, 0, 14), Vector3(-18, 0, 14)]:
			route.append(_ground(c + off, height_fn))
		routes.append(route)
	return routes


## Tolak titik di luar kota, di badan jalan, di taman, atau terlalu rapat.
func _is_safe_city_spot(p: Vector3, taken: Array) -> bool:
	if absf(p.x) > 240.0 or absf(p.z) > 240.0:
		return false
	for road: float in ROADS:
		if absf(p.x - road) < 13.0 or absf(p.z - road) < 13.0:
			return false
	if absf(p.x - PARK.x) < 33.0 and absf(p.z - PARK.y) < 33.0:
		return false
	for other: Vector3 in taken:
		if Vector2(p.x - other.x, p.z - other.z).length() < 13.0:
			return false
	return true


func _place_building(root: Node3D, at: Vector3, sz: Vector3, style: String, color: Color, height_fn: Callable) -> Node3D:
	var b := Building.new()
	b.position = _ground(at, height_fn)
	root.add_child(b)
	b.build(sz, style, color)
	return b


func _ground(p: Vector3, height_fn: Callable) -> Vector3:
	return Vector3(p.x, Kit.ground(height_fn, p.x, p.z), p.z)


func _spots(data: Dictionary, keys: Array, fallback: Array) -> Array:
	for k in keys:
		if not data.has(k):
			continue
		var raw: Variant = data[k]
		var list: Array = raw if raw is Array else [raw]
		var out: Array = []
		for item in list:
			var v: Variant = item
			if item is Dictionary:
				v = item.get("position", item.get("pos", item.get("center")))
			if v is Vector3:
				out.append(v)
			elif v is Vector2:
				out.append(Vector3(v.x, 0, v.y))
		if not out.is_empty():
			return out
	return fallback.duplicate()
