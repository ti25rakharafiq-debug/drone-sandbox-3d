class_name ParkedFighterJet
extends StaticBody3D
## Jet tempur parkir: tidak terbang, tidak patroli, tidak menembak. Bisa dihancurkan.

const SELF_PATH: String = "res://scripts/entities/v3/parked_fighter_jet.gd"
const FX_PATH: String = "res://scripts/combat/explosion_fx.gd"
const Mil = preload("res://scripts/visuals/v6_08_military.gd")
const APRON_RECT: Rect2 = Rect2(640.0, 780.0, 320.0, 75.0)
const SQUADRON_SIZE: int = 5
const SPACING: float = 52.0
const RESPAWN_TIME: float = 30.0
const VIEW_RANGE: float = 190.0
const POINTS: int = 450
const BOUNDS_MIN: Vector3 = Vector3(-6.0, 0.0, -9.0)
const BOUNDS_MAX: Vector3 = Vector3(6.0, 4.8, 8.0)

const BODY: Color = Color("#6f7b86")
const BODY_DARK: Color = Color("#56616b")
const RADOME: Color = Color("#2f353b")
const INTAKE: Color = Color("#14171a")
const GLASS: Color = Color("#2a4a63")
const GOLD: Color = Color("#8a6f2c")
const ORANGE: Color = Color("#f28c1e")
const METAL: Color = Color("#3a3d40")
const TIRE: Color = Color("#101112")
const POD: Color = Color("#c9ced2")

static var _jet_mesh: ArrayMesh
static var _paint_mat: StandardMaterial3D
static var _char_mat: StandardMaterial3D

var hp: float = 95.0
var max_hp: float = 95.0
var is_destroyed: bool = false
var destroyed: bool = false
var vehicle_type: String = "fighter_jet"
var entity_type: String = "aircraft"

var _model: MeshInstance3D
var _fire: CPUParticles3D
var _smoke: CPUParticles3D
var _timer: float = 0.0


static func spawn_squadron(parent: Node3D, base_rect: Rect2, height_fn: Callable) -> Array:
	var out: Array = []
	if not is_instance_valid(parent):
		return out
	var rect: Rect2 = apron_rect(base_rect)
	var center: Vector2 = rect.get_center()
	var spacing: float = minf(SPACING, (rect.size.x - 14.0) / float(SQUADRON_SIZE - 1))
	var script: GDScript = load(SELF_PATH) as GDScript
	if script == null or not script.can_instantiate():
		return out
	for i in range(SQUADRON_SIZE):
		var x: float = center.x + (float(i) - float(SQUADRON_SIZE - 1) * 0.5) * spacing
		var y: float = _height(height_fn, x, center.y)
		_add_marking(parent, Vector3(x, y, center.y))
		var jet: StaticBody3D = script.new() as StaticBody3D
		jet.name = "ParkedFighterJet%d" % (i + 1)
		jet.position = Vector3(x, y, center.y)
		jet.rotation.y = 0.2
		parent.add_child(jet)
		out.append(jet)
	Mil.apply(parent, height_fn)
	return out


## Rect militer penuh dipetakan ke strip apron secara proporsional (ikut skala map).
static func apron_rect(base_rect: Rect2) -> Rect2:
	if base_rect.size.x <= 0.0 or base_rect.size.y <= 0.0:
		return APRON_RECT
	# Rect pendek dianggap sudah berupa apron
	if base_rect.size.y < 200.0:
		return base_rect
	var from: Vector2 = Vector2(130.0 / 612.0, 508.0 / 612.0)
	var span: Vector2 = Vector2(320.0 / 612.0, 75.0 / 612.0)
	return Rect2(base_rect.position + base_rect.size * from, base_rect.size * span)


static func _height(height_fn: Callable, x: float, z: float) -> float:
	if height_fn.is_valid():
		var v: Variant = height_fn.call(x, z)
		if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
			return float(v)
	return 2.0


static func _add_marking(parent: Node3D, pos: Vector3) -> void:
	var st: Dictionary = _new_data()
	var white: Color = Color(0.82, 0.83, 0.80)
	var yellow: Color = Color(0.90, 0.72, 0.10)
	for side: float in [-1.0, 1.0]:
		_box(st, Vector3(0.25, 0.02, 24.0), Vector3(side * 9.0, 0.0, 0.0), white)
		_box(st, Vector3(18.25, 0.02, 0.25), Vector3(0.0, 0.0, side * 12.0), white)
	_box(st, Vector3(0.3, 0.02, 9.0), Vector3(0.0, 0.0, -7.0), yellow)
	_box(st, Vector3(4.0, 0.02, 0.3), Vector3(0.0, 0.0, -2.5), yellow)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "ApronMarking"
	mi.mesh = _commit(st)
	mi.material_override = _paint()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 190.0
	mi.position = pos + Vector3(0.0, 0.04, 0.0)
	parent.add_child(mi)


func _ready() -> void:
	collision_layer = 8
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("vehicles")
	add_to_group("aircraft")
	_model = MeshInstance3D.new()
	_model.mesh = _get_jet_mesh()
	_model.material_override = _paint()
	_model.visibility_range_end = VIEW_RANGE
	_model.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_model)
	add_child(Mil.ao_quad(13.0, 19.0))
	_shape(Vector3(2.2, 2.2, 16.0), Vector3(0.0, 2.0, -0.5))
	_shape(Vector3(11.6, 0.5, 4.4), Vector3(0.0, 1.9, 2.0))
	_shape(Vector3(4.2, 2.4, 2.6), Vector3(0.0, 3.6, 5.6))
	_fire = _emitter(20, 0.8, 0.5, Color(1.0, 0.45, 0.05, 0.9), true, Vector3(0.0, 2.4, 0.5))
	_smoke = _emitter(28, 3.6, 0.9, Color(0.07, 0.065, 0.06, 0.85), false, Vector3(0.0, 3.0, 0.5))
	set_process(false)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		reset()


func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
	var dealt: float = 0.0
	if not is_destroyed and damage > 0.0:
		dealt = damage
		if source_type == "drone_kinetic" or damage >= 20.0:
			dealt = maxf(damage * 2.8, 55.0)
		_take_damage(dealt)
	return {
		"hit": dealt > 0.0,
		"damage": dealt,
		"hp": hp,
		"destroyed": is_destroyed,
		"points": POINTS if is_destroyed and dealt > 0.0 else 0,
		"position": hit_pos,
		"impulse": impulse,
	}


func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
	if is_destroyed:
		return 0
	var dist: float = get_blast_distance(blast_origin)
	var reach: float = maxf(force, 14.0)
	if dist > reach:
		return 0
	_take_damage(damage * clampf(1.0 - 0.6 * dist / reach, 0.4, 1.0))
	return 1 if is_destroyed else 0


func get_blast_distance(pos: Vector3) -> float:
	var local: Vector3 = to_local(pos) if is_inside_tree() else pos - position
	return local.distance_to(local.clamp(BOUNDS_MIN, BOUNDS_MAX))


func reset() -> void:
	hp = max_hp
	is_destroyed = false
	destroyed = false
	_timer = 0.0
	set_process(false)
	if _model != null:
		_model.material_override = _paint()
		_model.position = Vector3.ZERO
		_model.rotation = Vector3.ZERO
	if _fire != null:
		_fire.emitting = false
	if _smoke != null:
		_smoke.emitting = false


func _take_damage(amount: float) -> void:
	hp = maxf(hp - amount, 0.0)
	if hp <= 0.0:
		_destroy()


func _destroy() -> void:
	is_destroyed = true
	destroyed = true
	_timer = RESPAWN_TIME
	set_process(true)
	_model.material_override = _burnt()
	_model.rotation = Vector3(0.04, 0.0, 0.11)
	_model.position = Vector3(0.0, -0.3, 0.0)
	_fire.emitting = true
	_smoke.emitting = true
	if not is_inside_tree():
		return
	var at: Vector3 = global_position
	var fx: GDScript = _fx()
	if fx != null:
		fx.call("spawn_target_blast", get_parent(), at + Vector3.UP * 1.6, "vehicle", 1.35)
		fx.call("spawn_scorch_decal", get_parent(), at, 6.0)
		fx.call("spawn_smoke_column", get_parent(), at + Vector3.UP * 2.0, 8.0, 1.5)
		fx.call("play_sound", get_tree(), "large", 1.1)
	var bus: Node = get_node_or_null("/root/EventBus")
	if bus != null and bus.has_signal("entity_destroyed"):
		bus.emit_signal("entity_destroyed", "aircraft", at, POINTS)


static func _fx() -> GDScript:
	if not ResourceLoader.exists(FX_PATH):
		return null
	var script: GDScript = load(FX_PATH) as GDScript
	if script == null or not script.can_instantiate():
		return null
	return script


func _shape(size: Vector3, pos: Vector3) -> void:
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = box
	cs.position = pos
	add_child(cs)


func _emitter(amount: int, life: float, size: float, color: Color, is_fire: bool, pos: Vector3) -> CPUParticles3D:
	var p: CPUParticles3D = CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.emitting = false
	p.position = pos
	p.direction = Vector3.UP
	p.spread = 25.0 if is_fire else 14.0
	p.initial_velocity_min = 1.2
	p.initial_velocity_max = 3.0
	p.gravity = Vector3(0.3, 0.7, 0.1)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 1.2
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.6
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_range_end = VIEW_RANGE
	var ramp: Gradient = Gradient.new()
	ramp.set_color(0, color)
	ramp.set_color(1, Color(color.r, color.g, color.b, 0.0))
	p.color_ramp = ramp
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE * size * 2.0
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	if is_fire:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var fx: GDScript = _fx()
	if fx != null:
		var tex: Variant = fx.call("soft_texture")
		if tex is Texture2D:
			mat.albedo_texture = tex
	quad.material = mat
	p.mesh = quad
	add_child(p)
	return p


static func _paint() -> StandardMaterial3D:
	if _paint_mat == null:
		_paint_mat = StandardMaterial3D.new()
		_paint_mat.vertex_color_use_as_albedo = true
		_paint_mat.vertex_color_is_srgb = true
		_paint_mat.roughness = 0.5
		_paint_mat.metallic = 0.25
		_paint_mat.albedo_texture = Mil.camo_texture()
		_paint_mat.uv1_triplanar = true
		_paint_mat.uv1_scale = Vector3.ONE * 0.3
	return _paint_mat


static func _burnt() -> StandardMaterial3D:
	if _char_mat == null:
		_char_mat = StandardMaterial3D.new()
		_char_mat.albedo_color = Color(0.045, 0.038, 0.032)
		_char_mat.roughness = 1.0
	return _char_mat


static func _get_jet_mesh() -> ArrayMesh:
	if _jet_mesh != null:
		return _jet_mesh
	var st: Dictionary = _new_data()
	# Badan, radome runcing (hidung ke -Z), dan punggung
	_tube(st, 0.95, 0.95, 10.0, Vector3(0.0, 2.0, 0.5), BODY)
	_tube(st, 0.55, 0.95, 2.4, Vector3(0.0, 2.0, -5.7), BODY)
	_tube(st, 0.02, 0.55, 2.2, Vector3(0.0, 2.0, -8.0), RADOME)
	_box(st, Vector3(0.9, 0.5, 6.0), Vector3(0.0, 2.85, 1.0), BODY_DARK)
	# Kanopi dengan bingkai emas
	_dome(st, Vector3(0.55, 0.62, 1.7), Vector3(0.0, 2.85, -3.8), GLASS)
	_box(st, Vector3(1.0, 0.08, 0.12), Vector3(0.0, 3.4, -3.4), GOLD)
	_box(st, Vector3(1.15, 0.1, 3.1), Vector3(0.0, 2.88, -3.8), GOLD)
	for s: float in [-1.0, 1.0]:
		# Air intake
		_box(st, Vector3(0.75, 1.0, 4.2), Vector3(s * 1.2, 1.8, -0.6), BODY_DARK)
		_box(st, Vector3(0.6, 0.8, 0.1), Vector3(s * 1.2, 1.8, -2.74), INTAKE)
		# Sayap swept, ujung oranye, strip skuadron
		_slab(st, [Vector3(s * 0.9, 1.9, -1.2), Vector3(s * 5.2, 1.9, 2.4), Vector3(s * 5.2, 1.9, 3.6), Vector3(s * 0.9, 1.9, 4.0)], Vector3(0.0, 0.18, 0.0), BODY)
		_slab(st, [Vector3(s * 5.2, 1.9, 2.4), Vector3(s * 6.0, 1.9, 3.07), Vector3(s * 6.0, 1.9, 3.53), Vector3(s * 5.2, 1.9, 3.6)], Vector3(0.0, 0.2, 0.0), ORANGE)
		_box(st, Vector3(0.22, 0.03, 1.5), Vector3(s * 4.2, 2.01, 2.7), ORANGE)
		# Stabilator datar
		_slab(st, [Vector3(s * 0.9, 1.85, 4.6), Vector3(s * 3.2, 1.85, 6.4), Vector3(s * 3.2, 1.85, 7.2), Vector3(s * 0.9, 1.85, 6.8)], Vector3(0.0, 0.14, 0.0), BODY_DARK)
		# Ekor vertikal kembar miring
		_slab(st, [Vector3(s * 0.7, 2.7, 3.4), Vector3(s * 1.7, 4.7, 5.7), Vector3(s * 1.7, 4.7, 6.7), Vector3(s * 0.7, 2.7, 6.5)], Vector3(0.14, -0.07 * s, 0.0), BODY)
		_slab(st, [Vector3(s * 1.52, 4.34, 5.29), Vector3(s * 1.7, 4.7, 5.7), Vector3(s * 1.7, 4.7, 6.7), Vector3(s * 1.52, 4.34, 6.66)], Vector3(0.17, -0.085 * s, 0.0), ORANGE)
		# Nosel afterburner
		_tube(st, 0.55, 0.46, 1.3, Vector3(s * 0.5, 2.0, 6.1), METAL)
		_tube(st, 0.36, 0.36, 0.06, Vector3(s * 0.5, 2.0, 6.76), INTAKE)
		# Drop tank dan rudal di bawah sayap
		_box(st, Vector3(0.12, 0.45, 1.0), Vector3(s * 2.5, 1.6, 2.0), BODY_DARK)
		_tube(st, 0.3, 0.3, 2.8, Vector3(s * 2.5, 1.15, 2.0), POD)
		_tube(st, 0.02, 0.3, 0.8, Vector3(s * 2.5, 1.15, 0.2), POD)
		_box(st, Vector3(0.1, 0.3, 0.8), Vector3(s * 4.0, 1.7, 2.7), BODY_DARK)
		_tube(st, 0.13, 0.13, 2.4, Vector3(s * 4.0, 1.45, 2.6), POD)
		_tube(st, 0.01, 0.13, 0.4, Vector3(s * 4.0, 1.45, 1.2), ORANGE)
		# Roda pendarat utama
		_box(st, Vector3(0.16, 1.2, 0.16), Vector3(s * 1.5, 1.0, 2.2), METAL)
		_wheel(st, 0.45, 0.32, Vector3(s * 1.6, 0.45, 2.2))
	# Roda hidung
	_box(st, Vector3(0.14, 1.0, 0.14), Vector3(0.0, 0.85, -4.6), METAL)
	_wheel(st, 0.36, 0.26, Vector3(0.0, 0.36, -4.6))
	_jet_mesh = _commit(st)
	return _jet_mesh


static func _new_data() -> Dictionary:
	return {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}


static func _commit(data: Dictionary) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["v"]
	arrays[Mesh.ARRAY_NORMAL] = data["n"]
	arrays[Mesh.ARRAY_COLOR] = data["c"]
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _vertex(data: Dictionary, p: Vector3, n: Vector3, color: Color) -> void:
	var v: PackedVector3Array = data["v"]
	var normals: PackedVector3Array = data["n"]
	var colors: PackedColorArray = data["c"]
	v.append(p)
	normals.append(n)
	colors.append(color)
	data["v"] = v
	data["n"] = normals
	data["c"] = colors


static func _add(data: Dictionary, mesh: PrimitiveMesh, xf: Transform3D, color: Color) -> void:
	var arrays: Array = mesh.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var nb: Basis = xf.basis.inverse().transposed()
	for i: int in indices:
		_vertex(data, xf * verts[i], (nb * normals[i]).normalized(), color)


static func _box(data: Dictionary, size: Vector3, pos: Vector3, color: Color) -> void:
	var m: BoxMesh = BoxMesh.new()
	m.size = size
	_add(data, m, Transform3D(Basis.IDENTITY, pos), color)


## Silinder sepanjang sumbu Z: front = radius sisi -Z, back = radius sisi +Z.
static func _tube(data: Dictionary, front: float, back: float, length: float, pos: Vector3, color: Color) -> void:
	var m: CylinderMesh = CylinderMesh.new()
	m.top_radius = front
	m.bottom_radius = back
	m.height = length
	m.radial_segments = 10
	m.rings = 0
	_add(data, m, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), pos), color)


static func _wheel(data: Dictionary, radius: float, width: float, pos: Vector3) -> void:
	var m: CylinderMesh = CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = width
	m.radial_segments = 10
	m.rings = 0
	_add(data, m, Transform3D(Basis(Vector3.BACK, PI * 0.5), pos), TIRE)


static func _dome(data: Dictionary, scale_v: Vector3, pos: Vector3, color: Color) -> void:
	var m: SphereMesh = SphereMesh.new()
	m.radius = 1.0
	m.height = 2.0
	m.radial_segments = 10
	m.rings = 5
	_add(data, m, Transform3D(Basis.from_scale(scale_v), pos), color)


static func _tri(data: Dictionary, a: Vector3, b: Vector3, c: Vector3, n: Vector3, color: Color) -> void:
	# Godot: sisi depan = urutan searah jarum jam
	var second: Vector3 = b
	var third: Vector3 = c
	if (c - a).cross(b - a).dot(n) < 0.0:
		second = c
		third = b
	_vertex(data, a, n, color)
	_vertex(data, second, n, color)
	_vertex(data, third, n, color)


## Pelat cembung tebal dari poligon planar; thick = vektor ketebalan.
static func _slab(data: Dictionary, pts: Array, thick: Vector3, color: Color) -> void:
	var half: Vector3 = thick * 0.5
	var up: Vector3 = thick.normalized()
	var count: int = pts.size()
	var center: Vector3 = Vector3.ZERO
	for p: Vector3 in pts:
		center += p / float(count)
	for i in range(1, count - 1):
		var a: Vector3 = pts[0]
		var b: Vector3 = pts[i]
		var c: Vector3 = pts[i + 1]
		_tri(data, a + half, b + half, c + half, up, color)
		_tri(data, a - half, b - half, c - half, -up, color)
	for i in range(count):
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[(i + 1) % count]
		var n: Vector3 = (b - a).cross(up).normalized()
		if n.dot((a + b) * 0.5 - center) < 0.0:
			n = -n
		_tri(data, a + half, b + half, b - half, n, color)
		_tri(data, a + half, b - half, a - half, n, color)
