class_name ImpactDamageSystem
extends Node
## Damage AoE dan penempatan target.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Tank = preload("res://scripts/combat/tank_actor.gd")
const Building = preload("res://scripts/combat/destructible_building.gd")
const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const Layout = preload("res://scripts/world/biome_layout.gd")

const ROADS := [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const PARK := Vector2(40, 40)
const MIL_BOUNDS := Layout.MILITARY_RECT
const PEOPLE_TYPES := ["npc", "tourist", "rider", "camel_rider", "soldier", "civilian", "pedestrian"]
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


## Ledakan payload: tank, gedung, kendaraan, NPC, dan satwa dalam radius.
## Pakai ini ATAU trigger_explosion untuk satu ledakan, jangan keduanya.
func trigger_payload_blast(origin: Vector3, radius: float = 22.0, damage: float = 140.0, cause: String = "payload") -> Dictionary:
	var summary := {"hits": 0, "vehicles": 0, "npcs": 0, "animals": 0, "tanks": 0, "buildings": 0}
	if not is_inside_tree() or radius <= 0.0:
		return summary
	var tree := get_tree()
	var world: Node = tree.current_scene if tree.current_scene != null else get_parent()
	_payload_visuals(world, origin, radius, cause)
	summary["destroyed"] = 0
	summary["points"] = 0
	if cause == "smoke_pod":
		return summary

	var direct: Dictionary = {}
	var managers: Dictionary = {}
	# Pindai scene: menangkap target/manager baru yang belum masuk grup apa pun
	_scan(world, world, direct, managers)
	for group: String in ["tanks", "destructible_buildings", "damageable"]:
		for node in tree.get_nodes_in_group(group):
			if node is Node3D and _manager_of(node, world) == null:
				direct[node] = true
			elif node is Node3D:
				managers[_manager_of(node, world)] = true

	for node: Variant in direct:
		var target := node as Node3D
		if target == null or target.is_queued_for_deletion() or _is_dead(target):
			continue
		var dist := origin.distance_to(target.global_position)
		if target.has_method("get_blast_distance"):
			dist = float(target.call("get_blast_distance", origin))
		if dist >= radius:
			continue
		var falloff := pow(1.0 - dist / radius, 1.5)
		var dealt := damage * falloff
		var hit := false
		if target.has_method("on_blast_hit"):
			hit = int(target.call("on_blast_hit", origin, 18.0 * falloff, dealt)) > 0
		elif target.has_method("apply_drone_impact"):
			var dir := (target.global_position - origin).normalized()
			var result: Dictionary = target.call("apply_drone_impact", dealt, origin, dir * dealt * 0.1, cause)
			hit = result.get("hit", false)
		if not hit:
			continue
		var key := _category(target)
		summary[key] = int(summary[key]) + 1
		summary["hits"] = int(summary["hits"]) + 1
		if _is_dead(target):
			summary["destroyed"] = int(summary["destroyed"]) + 1
			summary["points"] = int(summary["points"]) + _record_target(target, key, cause)

	# Manager NPC/satwa mengurus korbannya sendiri
	for manager: Node in managers:
		var alive: Array = []
		for child: Node in manager.get_children():
			if child is Node3D and child.is_in_group("damageable") and not _is_dead(child):
				alive.append(child)
		var count := int(manager.call("trigger_blast_in_radius", origin, radius, 18.0, damage))
		if count <= 0:
			continue
		var key := _manager_category(manager, alive)
		summary[key] = int(summary[key]) + count
		summary["hits"] = int(summary["hits"]) + count
		for member: Variant in alive:
			if is_instance_valid(member) and _is_dead(member):
				summary["destroyed"] = int(summary["destroyed"]) + 1
				summary["points"] = int(summary["points"]) + _record_target(member as Node3D, _category(member), cause)
	return summary


func _is_direct(node: Node) -> bool:
	return node is Tank or node is Building or node is Kit


## Manager terdekat di atas node (current_scene tidak dihitung). Tank/gedung/kendaraan selalu langsung.
func _manager_of(node: Node, world: Node) -> Node:
	if _is_direct(node):
		return null
	var p := node.get_parent()
	while p != null and p != world:
		if p.has_method("trigger_blast_in_radius"):
			return p
		p = p.get_parent()
	return null


func _scan(node: Node, world: Node, direct: Dictionary, managers: Dictionary) -> void:
	for child in node.get_children():
		if child != self and child.has_method("trigger_blast_in_radius") and not _is_direct(child):
			managers[child] = true
			continue
		if child is Node3D and child.has_method("on_blast_hit"):
			direct[child] = true
			continue
		_scan(child, world, direct, managers)


func _manager_category(manager: Node, members: Array) -> String:
	if not members.is_empty():
		return _category(members[0])
	var script: Script = manager.get_script()
	var id := (str(manager.name) + " " + (script.resource_path if script != null else "")).to_lower()
	if "wildlife" in id or "fish" in id or "animal" in id:
		return "animals"
	if "vehicle" in id or "convoy" in id or "traffic" in id:
		return "vehicles"
	return "npcs"


func _payload_visuals(world: Node, origin: Vector3, radius: float, cause: String) -> void:
	if world == null:
		return
	if cause == "smoke_pod":
		for i in 6:
			var off := Vector3(randf_range(-1.5, 1.5), randf_range(0.0, 1.0), randf_range(-1.5, 1.5))
			FX.spawn_smoke_puff(world, origin + off, Color(0.85, 0.3, 0.85, 0.8))
		return
	var scale_f := clampf(radius / 14.0, 0.6, 2.2)
	FX.spawn_target_blast(world, origin, "ground", scale_f)
	FX.play_sound(get_tree(), "large", clampf(radius / 14.0, 0.5, 1.8))
	# Bekas hangus & kolom asap hanya bila meledak dekat tanah
	var floor_y := Kit.ground(Callable(), origin.x, origin.z)
	var space := get_viewport().find_world_3d()
	if space != null:
		var query := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 0.5, origin + Vector3.DOWN * 8.0, 1)
		var ray := space.direct_space_state.intersect_ray(query)
		if not ray.is_empty():
			floor_y = (ray["position"] as Vector3).y
	if origin.y - floor_y < 6.0:
		var at := Vector3(origin.x, floor_y, origin.z)
		FX.spawn_scorch_decal(world, at, clampf(radius * 0.22, 2.0, 6.0))
		FX.spawn_smoke_column(world, at + Vector3.UP * 0.5, 6.0, scale_f)


func _is_dead(node: Node) -> bool:
	return node.get("destroyed") == true or node.get("is_destroyed") == true


func _category(node: Node) -> String:
	if node is Tank:
		return "tanks"
	if node is Building:
		return "buildings"
	if node is Kit:
		return "vehicles"
	return "npcs" if str(node.get("entity_type")) in PEOPLE_TYPES else "animals"


func _record_target(target: Node3D, key: String, cause: String) -> int:
	var type := ""
	var points := 0
	match key:
		"tanks":
			type = "tank"
			points = Tank.POINTS
		"buildings":
			type = "building"
			points = Building.POINTS
		"vehicles":
			type = "vehicle"
			var kind := str(target.get("vehicle_type"))
			if Kit.STATS.has(kind):
				points = int(Kit.STATS[kind]["points"])
		_:
			type = str(target.get("entity_type"))
			var value: Variant = target.get("points")
			if value != null:
				points = int(value)
	_record_kill(type, points, target.global_position, cause)
	return points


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

	var base: Rect2 = MIL_BOUNDS
	if world_data.get("military_bounds") is Rect2:
		base = base.merge(world_data["military_bounds"].abs()) if base.intersects(world_data["military_bounds"].abs()) else base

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
		var style: String = ["office", "office_chamfer", "office", "office_lshape"][i % 4]
		buildings.append(_place_building(world_root, city[i], sz, style, colors[i % colors.size()], height_fn))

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
			# Rute di dalam base diganti loop luas di bawah; rute luar base dipertahankan
			if route.size() >= 2 and not base.grow(20.0).has_point(Vector2(route[0].x, route[0].z)):
				routes.append(route)
	var outside := routes.slice(0, MAX_TANKS - 5)
	if outside.is_empty():
		for c: Vector3 in [Vector3(-430, 0, -390), Vector3(-385, 0, -430)]:
			var route: Array = []
			for off: Vector3 in [Vector3(-18, 0, -14), Vector3(18, 0, -14), Vector3(18, 0, 14), Vector3(-18, 0, 14)]:
				route.append(_ground(c + off, height_fn))
			outside.append(route)
	var result: Array = []
	for loop: Array in Tank.military_patrol_loops(base):
		result.append(loop.map(func(p: Vector3) -> Vector3: return _ground(p, height_fn)))
	result.append_array(outside)
	return result


## Tolak titik di luar kota, di badan jalan, di taman, atau terlalu rapat.
func _is_safe_city_spot(p: Vector3, taken: Array) -> bool:
	if absf(p.x) > 240.0 or absf(p.z) > 240.0:
		return false
	for road: float in ROADS:
		if absf(p.x - road) < 13.0 or absf(p.z - road) < 13.0:
			return false
	if absf(p.x - PARK.x) < 33.0 and absf(p.z - PARK.y) < 33.0:
		return false
	if Layout.get_road_factor(p.x, p.z) > 0.01:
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
