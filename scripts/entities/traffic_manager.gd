class_name TrafficManager
extends Node3D

const Vehicle = preload("res://scripts/entities/vehicle_actor.gd")
const FALLBACK := [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]

@export var car_count := 22
@export var motorcycle_count := 18
@export var military_truck_count := 2

var _vehicles: Array = []
var _drone_cache := Vehicle.DroneCache.new()

func setup(world_data: Dictionary, height_fn: Callable = Callable()) -> void:
	for v in _vehicles:
		v.queue_free()
	_vehicles.clear()
	var h := height_fn
	if not h.is_valid():
		h = world_data.get("height_fn", Callable())
	var xs: Array = []
	var zs: Array = []
	for c in world_data.get("road_grid_coords", []):
		if c is Vector2 or c is Vector2i:
			_add_unique(xs, float(c.x))
			_add_unique(zs, float(c.y))
		elif c is Vector3 or c is Vector3i:
			_add_unique(xs, float(c.x))
			_add_unique(zs, float(c.z))
		else:
			_add_unique(xs, float(c))
			_add_unique(zs, float(c))
	if xs.size() < 2 or zs.size() < 2:
		xs = FALLBACK.duplicate()
		zs = FALLBACK.duplicate()
	xs.sort()
	zs.sort()
	for i in car_count + motorcycle_count:
		var v := Vehicle.new()
		add_child(v)
		v.neighbors = _vehicles
		v.drone_provider = get_drone
		var type := "motorcycle"
		if i < car_count:
			type = "truck" if i % 9 == 4 else ("van" if i % 6 == 2 else "car")
		v.configure(type, xs, zs, h)
		_vehicles.append(v)
	# truk militer berkeliling di tepi dalam base militer
	var base: Rect2 = Rect2(300, 160, 360, 360)
	if world_data.get("military_bounds") is Rect2:
		base = world_data["military_bounds"].abs()
	var ring := base.grow(-14.0)
	for i in military_truck_count:
		var truck := Vehicle.new()
		add_child(truck)
		truck.neighbors = _vehicles
		truck.drone_provider = get_drone
		truck.configure("mil_truck", [ring.position.x, ring.end.x], [ring.position.y, ring.end.y], h)
		_vehicles.append(truck)

## Referensi drone bersama untuk semua kendaraan (dicari ulang tiap 0.5 detik).
func get_drone() -> Node3D:
	return _drone_cache.fetch(self)

func _add_unique(list: Array, value: float) -> void:
	if not list.has(value):
		list.append(value)

func get_active_vehicles() -> Array:
	return _vehicles.filter(func(v): return not v.is_destroyed)

func reset_all() -> void:
	for v in _vehicles:
		v.respawn()
