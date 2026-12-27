class_name DestructibleBuilding
extends StaticBody3D
## Bangunan multi-segmen yang bisa dirusak dan diruntuhkan.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const POINTS := 300
const SEG_RANGE := 650.0
const SEG_MARGIN := 35.0
const DETAIL_RANGE := 350.0
const DETAIL_MARGIN := 25.0

static var _glass_mat: StandardMaterial3D

class Segment:
	var node: MeshInstance3D
	var shape: CollisionShape3D
	var kind: String
	var center: Vector3
	var extent: Vector3
	var hp: float
	var alive: bool = true
	var color: Color
	var hits: int = 0
	var windows: Array[int] = []

var destroyed: bool = false
var total_hp: float = 0.0
var max_total_hp: float = 400.0

var _size := Vector3(8, 10, 8)
var _style: String = "office"
var _color := Color(0.6, 0.58, 0.54)
var _segments: Array[Segment] = []
var _scars: int = 0
var _window_xforms: Array[Transform3D] = []
var _windows_mm: MultiMesh


func _init() -> void:
	collision_layer = 4
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("destructible_buildings")


func build(size: Vector3, style: String, base_color: Color) -> void:
	_size = size
	_style = style
	_color = base_color
	_clear()
	match style:
		"tower":
			max_total_hp = 300.0
		"bunker":
			max_total_hp = 600.0
		_:
			max_total_hp = 420.0

	var floors := clampi(int(round(size.y / 3.5)), 1, 8)
	var fh := size.y / floors
	var th := 0.7 if style == "bunker" else 0.35
	var wall_hp := max_total_hp * 0.55 / (floors * 4)
	for i in floors:
		var y := fh * (i + 0.5)
		for s in [-1.0, 1.0]:
			var front := _add_segment("facade", Vector3(size.x, fh - 0.04, th), Vector3(0, y, s * (size.z - th) * 0.5), base_color, wall_hp)
			var side := _add_segment("facade", Vector3(th, fh - 0.04, size.z - th * 2.0), Vector3(s * (size.x - th) * 0.5, y, 0), base_color.darkened(0.08), wall_hp)
			if style != "bunker":
				_add_windows(front, size.x, fh, th, s, true)
				_add_windows(side, size.z - th * 2.0, fh, th, s, false)
	_add_segment("core", Vector3(size.x * 0.55, size.y - 0.1, size.z * 0.55), Vector3(0, size.y * 0.5, 0), Color(0.14, 0.13, 0.12), max_total_hp * 0.25)
	var roof := _add_segment("top", Vector3(size.x + 0.3, 0.4, size.z + 0.3), Vector3(0, size.y + 0.2, 0), base_color.darkened(0.35), max_total_hp * 0.2)
	if style == "tower":
		var pole := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.12, 3.0, 0.12)
		pole.mesh = bm
		pole.material_override = FX.make_mat(Color(0.2, 0.2, 0.2))
		pole.position.y = 1.7
		pole.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_set_range(pole, DETAIL_RANGE, DETAIL_MARGIN)
		roof.node.add_child(pole)
	_build_window_mesh()
	total_hp = max_total_hp
	destroyed = false
	_scars = 0


func rebuild() -> void:
	build(_size, _style, _color)


func _clear() -> void:
	_segments.clear()
	_window_xforms.clear()
	_windows_mm = null
	for c in get_children():
		remove_child(c)
		c.queue_free()


func _add_segment(kind: String, sz: Vector3, at: Vector3, color: Color, hit_points: float) -> Segment:
	var seg := Segment.new()
	seg.kind = kind
	seg.center = at
	seg.extent = sz
	seg.hp = hit_points
	seg.color = color
	seg.node = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	seg.node.mesh = bm
	seg.node.material_override = FX.make_mat(color)
	seg.node.position = at
	_set_range(seg.node, SEG_RANGE, SEG_MARGIN)
	add_child(seg.node)
	seg.shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	seg.shape.shape = box
	seg.shape.position = at
	add_child(seg.shape)
	_segments.append(seg)
	return seg


func _set_range(gi: GeometryInstance3D, range_end: float, margin: float) -> void:
	gi.visibility_range_end = range_end
	gi.visibility_range_end_margin = margin


## Hanya mencatat transform; semua jendela digambar 1 MultiMesh per gedung.
func _add_windows(seg: Segment, width: float, fh: float, th: float, s: float, along_x: bool) -> void:
	var count := clampi(int(width / 2.2), 1, 6)
	for i in count:
		var off := (i + 0.5) * width / count - width * 0.5
		var sz := Vector3(1.1, fh * 0.45, 0.06)
		var at := Vector3(off, 0, s * (th * 0.5 + 0.02))
		if not along_x:
			sz = Vector3(0.06, fh * 0.45, 1.1)
			at = Vector3(s * (th * 0.5 + 0.02), 0, off)
		seg.windows.append(_window_xforms.size())
		_window_xforms.append(Transform3D(Basis.from_scale(sz), seg.center + at))


func _build_window_mesh() -> void:
	if _window_xforms.is_empty():
		return
	if _glass_mat == null:
		_glass_mat = FX.make_mat(Color(0.35, 0.6, 0.75)).duplicate() as StandardMaterial3D
		_glass_mat.metallic = 0.6
		_glass_mat.roughness = 0.15
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	mesh.material = _glass_mat
	_windows_mm = MultiMesh.new()
	_windows_mm.transform_format = MultiMesh.TRANSFORM_3D
	_windows_mm.mesh = mesh
	_windows_mm.instance_count = _window_xforms.size()
	for i in _window_xforms.size():
		_windows_mm.set_instance_transform(i, _window_xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _windows_mm
	_set_range(mmi, DETAIL_RANGE, DETAIL_MARGIN)
	add_child(mmi)


func _dist_to_segment(p: Vector3, seg: Segment) -> float:
	var half := seg.extent * 0.5
	var q := p.clamp(seg.center - half, seg.center + half)
	return p.distance_to(q)


func get_blast_distance(pos: Vector3) -> float:
	var p := to_local(pos)
	var half := Vector3(_size.x * 0.5, 0, _size.z * 0.5)
	var q := p.clamp(-half, Vector3(half.x, _size.y, half.z))
	return p.distance_to(q)


func _nearest_segment(p: Vector3, include_core: bool) -> Segment:
	var best: Segment = null
	var best_d := INF
	for seg in _segments:
		if not seg.alive or (seg.kind == "core" and not include_core):
			continue
		var d := _dist_to_segment(p, seg)
		if d < best_d:
			best_d = d
			best = seg
	return best


func apply_drone_impact(damage: float, hit_pos: Vector3, impulse: Vector3, source_type: String) -> Dictionary:
	if destroyed:
		return {"hit": false, "destroyed": false, "entity_type": "building", "points": 0, "armor_zone": "none"}
	var p := to_local(hit_pos)
	var remaining := maxf(0.0, damage) * (0.5 if _style == "bunker" else 1.0)
	var zone := "none"
	var push := global_transform.basis.inverse() * impulse.limit_length(6.0)
	while remaining > 0.0:
		var seg := _nearest_segment(p, false)
		if seg == null:
			seg = _nearest_segment(p, true)
		if seg == null:
			break
		if zone == "none":
			zone = seg.kind
			_add_scar(p, seg)
			# Sebagian gelombang kejut menembus ke inti
			if seg.kind != "core":
				var core_part := remaining * 0.25
				remaining -= core_part
				remaining += _damage_core(core_part)
		var taken := minf(seg.hp, remaining)
		seg.hp -= taken
		total_hp -= taken
		remaining -= taken
		if seg.hp <= 0.001:
			_break_segment(seg, p, push)
		else:
			# Ganti ke varian gelap dari cache; material bersama tidak dimutasi
			seg.hits += 1
			seg.node.material_override = FX.make_mat(seg.color.darkened(1.0 - pow(0.88, seg.hits)))

	get_tree().call_group("procedural_audio", "play_impact", clampf(damage / 100.0, 0.2, 1.0))
	call_deferred("_dust", hit_pos)
	var killed := total_hp < max_total_hp * 0.2
	if killed:
		destroyed = true
		total_hp = 0.0
		call_deferred("_collapse")
		var bus := get_node_or_null("/root/EventBus")
		if bus != null and bus.has_signal("entity_destroyed"):
			bus.emit_signal("entity_destroyed", "building", global_position, POINTS)
	return {"hit": zone != "none", "destroyed": killed, "entity_type": "building", "points": POINTS if killed else 0, "armor_zone": zone}


func _damage_core(amount: float) -> float:
	for seg in _segments:
		if seg.kind == "core" and seg.alive:
			var taken := minf(seg.hp, amount)
			seg.hp -= taken
			total_hp -= taken
			if seg.hp <= 0.001:
				seg.alive = false
				seg.shape.set_deferred("disabled", true)
			return amount - taken
	return amount


func _add_scar(p: Vector3, seg: Segment) -> void:
	if _scars >= 14:
		return
	_scars += 1
	var half := seg.extent * 0.5
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = randf_range(0.35, 0.65)
	sm.height = sm.radius * 0.5
	sm.radial_segments = 7
	sm.rings = 3
	mi.mesh = sm
	mi.material_override = FX.make_mat(Color(0.04, 0.035, 0.03))
	var local := p.clamp(seg.center - half, seg.center + half) - seg.center
	mi.position = local
	if seg.kind == "facade":
		if seg.extent.x < seg.extent.z:
			mi.rotation.z = PI / 2
			mi.position.x = half.x * signf(seg.center.x)
		else:
			mi.rotation.x = PI / 2
			mi.position.z = half.z * signf(seg.center.z)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(mi, DETAIL_RANGE, DETAIL_MARGIN)
	seg.node.add_child(mi)


func _break_segment(seg: Segment, hit_local: Vector3, push: Vector3) -> void:
	seg.alive = false
	seg.node.visible = false
	seg.shape.set_deferred("disabled", true)
	if _windows_mm != null:
		for i in seg.windows:
			_windows_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), seg.center))
	if seg.kind != "core":
		call_deferred("_shatter", seg.center, seg.extent, hit_local, push)


func _shatter(center: Vector3, extent: Vector3, hit_local: Vector3, push: Vector3) -> void:
	for i in 6:
		var off := Vector3(randf_range(-0.5, 0.5), randf_range(-0.5, 0.5), randf_range(-0.5, 0.5)) * extent
		var sz := Vector3(randf_range(0.25, 0.8), randf_range(0.2, 0.6), randf_range(0.25, 0.6))
		var vel := (center + off - hit_local).normalized() * randf_range(1.0, 4.0) + push * 0.4
		var at := to_global(center + off)
		FX.spawn_debris(get_parent(), at, sz, _color.darkened(randf() * 0.4), global_transform.basis * vel, randf_range(5.0, 8.0))
	FX.spawn_smoke_puff(get_parent(), to_global(center), Color(0.65, 0.62, 0.57, 0.75))


func _dust(at: Vector3) -> void:
	FX.spawn_smoke_puff(get_parent(), at, Color(0.6, 0.57, 0.52, 0.7))


func _collapse() -> void:
	for seg in _segments:
		seg.alive = false
	for c in get_children():
		if c is CollisionShape3D:
			c.set_deferred("disabled", true)
		remove_child(c)
		c.queue_free()
	_segments.clear()

	var pile_h := minf(1.6, _size.y * 0.18)
	for i in 18:
		var sz := Vector3(randf_range(0.8, _size.x * 0.35), randf_range(0.3, pile_h), randf_range(0.8, _size.z * 0.35))
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sz
		mi.mesh = bm
		mi.material_override = FX.make_mat(_color.darkened(randf_range(0.15, 0.55)))
		mi.position = Vector3(randf_range(-0.4, 0.4) * _size.x, sz.y * 0.35, randf_range(-0.4, 0.4) * _size.z)
		mi.rotation = Vector3(randf_range(-0.35, 0.35), randf_range(-PI, PI), randf_range(-0.35, 0.35))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_set_range(mi, SEG_RANGE, SEG_MARGIN)
		add_child(mi)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(_size.x * 0.85, pile_h * 0.7, _size.z * 0.85)
	cs.shape = box
	cs.position.y = box.size.y * 0.5
	add_child(cs)

	for i in 20:
		var off := Vector3(randf_range(-0.5, 0.5) * _size.x, randf_range(0.2, 0.9) * _size.y, randf_range(-0.5, 0.5) * _size.z)
		var sz := Vector3(randf_range(0.4, 1.3), randf_range(0.3, 0.8), randf_range(0.3, 1.0))
		var vel := Vector3(off.x * 0.5, randf_range(-1.0, 3.0), off.z * 0.5)
		FX.spawn_debris(get_parent(), to_global(off), sz, _color.darkened(randf() * 0.4), global_transform.basis * vel, randf_range(5.0, 8.0))
	for i in 5:
		var off := Vector3(randf_range(-0.5, 0.5) * _size.x, 0.8, randf_range(-0.5, 0.5) * _size.z)
		FX.spawn_smoke_puff(get_parent(), to_global(off), Color(0.6, 0.57, 0.52, 0.85))
	get_tree().call_group("procedural_audio", "play_explosion", 0.9)
