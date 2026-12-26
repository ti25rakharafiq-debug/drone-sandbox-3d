class_name TrafficManager
extends Node3D

const Vehicle = preload("res://scripts/entities/vehicle_actor.gd")
const FALLBACK := [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]

@export var car_count := 22
@export var motorcycle_count := 18

var _vehicles: Array = []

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
		v.configure("car" if i < car_count else "motorcycle", xs, zs, h)
		_vehicles.append(v)

func _add_unique(list: Array, value: float) -> void:
	if not list.has(value):
		list.append(value)

func get_active_vehicles() -> Array:
	return _vehicles.filter(func(v): return not v.is_destroyed)

func reset_all() -> void:
	for v in _vehicles:
		v.respawn()
