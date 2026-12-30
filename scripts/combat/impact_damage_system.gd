class_name ImpactDamageSystem
extends Node
## Damage AoE dan penempatan target.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const Polish = preload("res://scripts/visuals/v6_11_polish.gd")
const Tank = preload("res://scripts/combat/tank_actor.gd")
const Building = preload("res://scripts/combat/destructible_building.gd")
const Kit = preload("res://scripts/entities/vehicle_actor.gd")
const Layout = preload("res://scripts/world/biome_layout.gd")

const ROADS := [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const CITY_SPOT_LIMIT := 320.0
const CITY_CORNER_CUT := 540.0
const FLAGS_PATH := "res://scripts/world/v3_feature_flags.gd"
const TANK_MARGIN := 6.0
const PARK := Vector2(40, 40)
const MIL_BOUNDS := Layout.MILITARY_RECT
const PEOPLE_TYPES := ["npc", "tourist", "rider", "camel_rider", "soldier", "civilian", "pedestrian"]
const MAX_TANKS := 8

static var _flags_script: GDScript = null
static var _flags_checked := false
static var _kill_args: Array = []
static var _kill_args_ready := false


func _ready() -> void:
	add_to_group("impact_damage_system")


func setup(_a: Variant = null, _b: Variant = null, _c: Variant = null, _d: Variant = null) -> void:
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
		if target == null or not (target.has_method("apply_drone_impact") or target.has_method("on_blast_hit")):
			continue
		var dist := pos.distance_to(target.global_position)
		if target.has_method("get_blast_distance"):
			dist = target.call("get_blast_distance", pos)
		if dist >= radius:
			continue
		var damage := max_damage * pow(1.0 - dist / radius, 1.5)
		var dir := (target.global_position - pos).normalized()
		var result: Dictionary = {}
		if target.has_method("apply_drone_impact"):
			result = target.call("apply_drone_impact", damage, pos, dir * damage * 0.1, source_type)
		elif not _is_dead(target):
			# Jet / perahu yang hanya punya on_blast_hit
			var falloff := pow(1.0 - dist / radius, 1.5)
			var count := int(target.call("on_blast_hit", pos, 18.0 * falloff, damage))
			if count > 0:
				var key := _category(target)
				result = {"hit": true, "destroyed": _is_dead(target), "entity_type": _type_name(key, target),
					"points": _points_of(target, key)}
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
	var summary := {"hits": 0, "vehicles": 0, "npcs": 0, "animals": 0, "tanks": 0, "buildings": 0,
		"aircraft": 0, "boats": 0}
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
	if "watercraft" in id or "boat" in id:
		return "boats"
	if "fighter" in id or "aircraft" in id:
		return "aircraft"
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
		Polish.spawn_dust_ring(world, at, clampf(radius * 0.3, 2.0, 7.0))
		FX.spawn_smoke_column(world, at + Vector3.UP * 0.5, 6.0, scale_f)


func _is_dead(node: Node) -> bool:
	if node.get("destroyed") == true or node.get("is_destroyed") == true:
		return true
	return node.has_method("is_destroyed") and node.call("is_destroyed") == true


func _category(node: Node) -> String:
	if node is Tank:
		return "tanks"
	if node is Building:
		return "buildings"
	var vehicle_kind := _text_prop(node, "vehicle_type")
	var entity_kind := _text_prop(node, "entity_type")
	if vehicle_kind == "aircraft" or entity_kind == "aircraft":
		return "aircraft"
	if vehicle_kind == "boat" or entity_kind == "boat":
		return "boats"
	if node is Kit or vehicle_kind != "":
		return "vehicles"
	return "npcs" if entity_kind in PEOPLE_TYPES else "animals"


func _text_prop(node: Node, prop: String) -> String:
	var value: Variant = node.get(prop)
	return "" if value == null else str(value)


func _type_name(key: String, node: Node) -> String:
	match key:
		"tanks":
			return "tank"
		"buildings":
			return "building"
		"vehicles":
			return "vehicle"
		"aircraft":
			return "aircraft"
		"boats":
			return "boat"
	return _text_prop(node, "entity_type")


func _points_of(node: Node, key: String) -> int:
	match key:
		"tanks":
			return Tank.POINTS
		"buildings":
			return Building.POINTS
	var value: Variant = node.get("points")
	if value != null:
		return int(value)
	var kind := _text_prop(node, "vehicle_type")
	if Kit.STATS.has(kind):
		return int(Kit.STATS[kind]["points"])
	return 0


func _record_target(target: Node3D, key: String, cause: String) -> int:
	var points := _points_of(target, key)
	_record_kill(_type_name(key, target), points, target.global_position, cause)
	return points


# Menyesuaikan dengan signature GameState.record_kill berdasarkan nama/tipe parameter
func _record_kill(entity_type: String, points: int, pos: Vector3, source_type: String) -> void:
	var gs := get_tree().root.get_node_or_null("GameState")
	if gs == null or not gs.has_method("record_kill"):
		return
	if not _kill_args_ready:
		for info in gs.get_method_list():
			if info["name"] == "record_kill":
				_kill_args = info["args"]
				_kill_args_ready = true
				break
	if not _kill_args_ready:
		return
	var args: Array = []
	for a in _kill_args:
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


func spawn_destructible_targets(world_root: Node3D, world_data: Dictionary, height_fn: Callable = Callable()) -> Dictionary:
	var tanks: Array = []
	var buildings: Array = []

	# Sengaja tidak digabung dengan world_data.military_bounds: tank & menara tetap di MILITARY_RECT.
	var base: Rect2 = MIL_BOUNDS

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
		# Cadangan lebih dari 12 karena sebagian ditolak (taman, rumah ibadah, gedung bolong).
		for c: Vector2 in [Vector2(-40, -40), Vector2(40, -40), Vector2(-40, 40), Vector2(-120, -40),
				Vector2(120, -40), Vector2(-120, 40), Vector2(120, 40), Vector2(-40, -120),
				Vector2(40, -120), Vector2(-40, 120), Vector2(40, 120), Vector2(-120, -120),
				Vector2(120, -120), Vector2(-120, 120), Vector2(120, 120), Vector2(-200, -40),
				Vector2(200, -40), Vector2(-200, 40), Vector2(200, 40), Vector2(-40, -200),
				Vector2(40, -200), Vector2(-40, 200), Vector2(40, 200), Vector2(-280, -40),
				Vector2(280, -40), Vector2(-280, 40), Vector2(280, 40)]:
			var spot := Vector3(c.x, 2.0, c.y)
			if city.size() < 12 and _is_safe_city_spot(spot, city):
				city.append(spot)

	var colors := [Color(0.66, 0.62, 0.55), Color(0.55, 0.3, 0.24), Color(0.45, 0.52, 0.6), Color(0.72, 0.7, 0.66)]
	var city_count := mini(city.size(), 12)
	for i in city_count:
		var sz := Vector3(randf_range(7, 11), randf_range(7, 18), randf_range(7, 11))
		var style: String = ["office", "office_chamfer", "office", "office_lshape"][i % 4]
		buildings.append(_place_building(world_root, city[i], sz, style, colors[i % colors.size()], height_fn))

	# menara & bunker di dalam base: di luar jalur truk, rute tank, dan gerbang barat
	var mil_spots := [Vector2(0.11, 0.11), Vector2(0.89, 0.89), Vector2(0.89, 0.11), Vector2(0.11, 0.89),
			Vector2(0.5, 0.11), Vector2(0.89, 0.3), Vector2(0.3, 0.11), Vector2(0.89, 0.5)]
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


## Hanya rute yang seluruh titiknya di dalam base.grow(-TANK_MARGIN).
func _tank_routes(world_data: Dictionary, base: Rect2, height_fn: Callable) -> Array:
	var inner: Rect2 = base.grow(-TANK_MARGIN)
	var result: Array = []
	for loop: Array in Tank.military_patrol_loops(base):
		_add_route(result, loop, inner, height_fn)

	# Cadangan: rute dari world_data yang memang berada di dalam markas.
	if result.is_empty():
		var raw: Variant = world_data.get("tank_patrol_routes", [])
		if raw is Array:
			for r: Variant in raw:
				if r is Array or r is PackedVector3Array:
					_add_route(result, r, inner, height_fn)

	# Cadangan terakhir: satu loop di tengah markas, jauh dari apron jet.
	if result.is_empty():
		_add_route(result, [Vector3(620, 0, 440), Vector3(760, 0, 440), Vector3(760, 0, 540),
			Vector3(620, 0, 540)], inner, height_fn)
	return result.slice(0, MAX_TANKS)


func _add_route(result: Array, points: Variant, inner: Rect2, height_fn: Callable) -> void:
	var route: Array = []
	for p: Variant in points:
		if not p is Vector3:
			continue
		var v: Vector3 = p
		if not inner.has_point(Vector2(v.x, v.z)):
			return
		route.append(_ground(v, height_fn))
	if route.size() >= 2:
		result.append(route)


## Tolak titik di luar kota, di badan jalan, di taman, atau terlalu rapat.
func _is_safe_city_spot(p: Vector3, taken: Array) -> bool:
	if absf(p.x) > CITY_SPOT_LIMIT or absf(p.z) > CITY_SPOT_LIMIT:
		return false
	if absf(p.x) + absf(p.z) > CITY_CORNER_CUT:
		return false
	if _flag_near("is_near_worship", p, 26.0) or _flag_near("is_near_hollow_building", p, 28.0):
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


## Aman bila v3_feature_flags.gd belum ada di repo.
func _flag_near(method: String, p: Vector3, radius: float) -> bool:
	if not _flags_checked:
		_flags_checked = true
		if ResourceLoader.exists(FLAGS_PATH):
			var loaded: Variant = load(FLAGS_PATH)
			if loaded is GDScript and loaded.can_instantiate():
				_flags_script = loaded
	if _flags_script == null:
		return false
	var near: Variant = _flags_script.call(method, p.x, p.z, radius)
	return near == true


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
