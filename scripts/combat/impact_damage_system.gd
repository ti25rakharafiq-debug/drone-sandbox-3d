class_name ImpactDamageSystem
extends Node
## Damage AoE dan penempatan target.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Tank = preload("res://scripts/combat/tank_actor.gd")
const Building = preload("res://scripts/combat/destructible_building.gd")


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

	var bases := _spots(world_data, ["military_bases", "military_base", "bases"], [Vector3(160, 0, -140), Vector3(-180, 0, 150)])
	var forests := _spots(world_data, ["forest_edges", "forests", "forest"], [Vector3(-150, 0, -120), Vector3(130, 0, 170)])
	var tank_spots: Array = bases + forests
	for i in 7:
		var c: Vector3 = tank_spots[i % tank_spots.size()]
		c += Vector3((i / tank_spots.size()) * 22.0, 0, (i % 3) * 8.0)
		var route: Array = []
		for off in [Vector3(-14, 0, -10), Vector3(14, 0, -10), Vector3(14, 0, 10), Vector3(-14, 0, 10)]:
			route.append(_ground(c + off, height_fn))
		var tank := Tank.new()
		tank.name = "Tank_%d" % i
		world_root.add_child(tank)
		tank.setup(route, height_fn)
		tanks.append(tank)

	var city := _spots(world_data, ["city_spots", "buildings", "city_positions"], [])
	if city.is_empty():
		for x in 4:
			for z in 3:
				city.append(Vector3(-45 + x * 30, 0, -30 + z * 30))
	var towers := _spots(world_data, ["towers", "military_towers"], [])
	if towers.is_empty():
		for b in bases:
			towers.append(b + Vector3(30, 0, 25))

	var colors := [Color(0.66, 0.62, 0.55), Color(0.55, 0.3, 0.24), Color(0.45, 0.52, 0.6), Color(0.72, 0.7, 0.66)]
	var city_count := mini(city.size(), 12)
	for i in city_count:
		var sz := Vector3(randf_range(7, 11), randf_range(7, 18), randf_range(7, 11))
		buildings.append(_place_building(world_root, city[i], sz, "office", colors[i % colors.size()], height_fn))
	# Lengkapi sampai minimal 12, maksimal 16 dengan menara dan bunker
	var total := clampi(city_count + towers.size(), 12, 16)
	for i in total - city_count:
		var c: Vector3 = towers[i % towers.size()] + Vector3((i / towers.size()) * 16.0, 0, 0)
		if i % 2 == 0:
			buildings.append(_place_building(world_root, c, Vector3(4.5, 14, 4.5), "tower", Color(0.38, 0.4, 0.3), height_fn))
		else:
			buildings.append(_place_building(world_root, c, Vector3(9, 3.5, 7), "bunker", Color(0.42, 0.43, 0.38), height_fn))
	return {"tanks": tanks, "buildings": buildings}


func _place_building(root: Node3D, at: Vector3, sz: Vector3, style: String, color: Color, height_fn: Callable) -> Node3D:
	var b := Building.new()
	b.position = _ground(at, height_fn)
	root.add_child(b)
	b.build(sz, style, color)
	return b


func _ground(p: Vector3, height_fn: Callable) -> Vector3:
	if height_fn.is_valid():
		var h: float = height_fn.call(p.x, p.z)
		return Vector3(p.x, h, p.z)
	return p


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
