class_name DestructibleBuilding
extends StaticBody3D
## Bangunan multi-segmen yang bisa dirusak dan diruntuhkan.

const FX = preload("res://scripts/combat/explosion_fx.gd")
const V6City = preload("res://scripts/visuals/v6_06_city.gd")
const GLASS_SHADER := """
shader_type spatial;
render_mode specular_schlick_ggx;
varying float lit;
varying float local_y;
void vertex() {
	lit = COLOR.a;
	local_y = VERTEX.y + 0.5;
}
void fragment() {
	vec3 cool = mix(vec3(0.10, 0.18, 0.27), vec3(0.34, 0.52, 0.68), local_y);
	vec3 warm = mix(vec3(0.45, 0.28, 0.12), vec3(0.95, 0.76, 0.42), local_y);
	float on = step(0.5, lit);
	ALBEDO = mix(cool, warm * 0.5, on);
	EMISSION = warm * on * 0.55;
	METALLIC = 0.3 * (1.0 - on);
	ROUGHNESS = 0.18;
}
"""
const POINTS := 300
const SEG_RANGE := 190.0
const SEG_MARGIN := 20.0
const DETAIL_RANGE := 95.0
const DETAIL_MARGIN := 15.0
const MAX_CRACKS := 12

static var _glass_mat: ShaderMaterial
static var _box_cache: Dictionary = {}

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
	var basis: Basis = Basis.IDENTITY

var destroyed: bool = false
var total_hp: float = 0.0
var max_total_hp: float = 400.0

var _size := Vector3(8, 10, 8)
var _style: String = "office"
var _color := Color(0.6, 0.58, 0.54)
var _segments: Array[Segment] = []
var _scars: int = 0
var _cracks: int = 0
var _window_xforms: Array[Transform3D] = []
var _windows_mm: MultiMesh
var _intact: MeshInstance3D


func _init() -> void:
	collision_layer = 4
	collision_mask = 0
	add_to_group("damageable")
	add_to_group("destructible_buildings")


## style: "office", "tower", "bunker"; boleh diberi akhiran "chamfer" atau "lshape"
## (mis. "office_chamfer", "office_lshape") untuk denah sudut terpotong / bentuk L.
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
	var poly := _footprint()
	var axis_aligned := not style.contains("chamfer")
	var wall_hp := max_total_hp * 0.55 / (floors * poly.size())
	for i in floors:
		var y := fh * (i + 0.5)
		for e in poly.size():
			var a := poly[e]
			var b := poly[(e + 1) % poly.size()]
			var d := b - a
			var n := Vector2(d.y, -d.x).normalized()
			var mid := (a + b) * 0.5 - n * th * 0.5
			var length := d.length()
			var side_wall := axis_aligned and absf(n.x) > 0.9
			if side_wall:
				# Dinding samping dipendekkan di sudut luar (tanpa z-fight), diperpanjang di sudut dalam
				var t0 := -th if _is_convex(poly, e) else th
				var t1 := -th if _is_convex(poly, (e + 1) % poly.size()) else th
				length += t0 + t1
				mid += d.normalized() * (t1 - t0) * 0.5
			var wall_basis := Basis(Vector3.UP, atan2(n.x, n.y))
			var shade := base_color.darkened(0.08) if absf(n.x) > 0.3 else base_color
			var wall := _add_segment("facade", Vector3(length, fh - 0.04, th), Vector3(mid.x, y, mid.y), shade, wall_hp, wall_basis)
			if style != "bunker":
				_add_windows(wall, fh, th)

	var core_size := Vector3(size.x * 0.55, size.y - 0.1, size.z * 0.55)
	var core_at := Vector3(0, size.y * 0.5, 0)
	if _is_l():
		core_size.z = size.z * 0.3
		core_at.z = -size.z * 0.25
	_add_segment("core", core_size, core_at, Color(0.14, 0.13, 0.12), max_total_hp * 0.25)
	var roof := _add_roof(poly, base_color.darkened(0.35), max_total_hp * 0.2)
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
	_build_intact_mesh()
	_add_grounding()
	total_hp = max_total_hp
	destroyed = false
	_scars = 0
	_cracks = 0


# Fake AO: bayangan lembut di kaki gedung.
func _add_grounding() -> void:
	var skirt := MeshInstance3D.new()
	skirt.name = "V6_06_Skirt"
	skirt.mesh = V6City.skirt_mesh()
	skirt.scale = Vector3(_size.x + 3.2, 1.0, _size.z + 3.2)
	skirt.position.y = 0.14
	skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(skirt, SEG_RANGE, SEG_MARGIN)
	add_child(skirt)


func _is_l() -> bool:
	return _style.contains("lshape") or _style.contains("l_shape")


## Denah (x, z) lokal, urut searah jarum jam dilihat dari atas.
func _footprint() -> PackedVector2Array:
	var hx := _size.x * 0.5
	var hz := _size.z * 0.5
	if _style.contains("chamfer"):
		var c := minf(hx, hz) * 0.35
		return PackedVector2Array([Vector2(hx, hz - c), Vector2(hx - c, hz), Vector2(-hx + c, hz), Vector2(-hx, hz - c),
			Vector2(-hx, -hz + c), Vector2(-hx + c, -hz), Vector2(hx - c, -hz), Vector2(hx, -hz + c)])
	if _is_l():
		return PackedVector2Array([Vector2(hx, 0), Vector2(0, 0), Vector2(0, hz), Vector2(-hx, hz),
			Vector2(-hx, -hz), Vector2(hx, -hz)])
	return PackedVector2Array([Vector2(hx, hz), Vector2(-hx, hz), Vector2(-hx, -hz), Vector2(hx, -hz)])


func _is_convex(poly: PackedVector2Array, i: int) -> bool:
	var prev := poly[(i - 1 + poly.size()) % poly.size()]
	var next := poly[(i + 1) % poly.size()]
	return (poly[i] - prev).cross(next - poly[i]) > 0.0


func _add_roof(poly: PackedVector2Array, color: Color, hit_points: float) -> Segment:
	var at := Vector3(0, _size.y + 0.2, 0)
	var box_size := Vector3(_size.x + 0.3, 0.4, _size.z + 0.3)
	var roof := _add_segment("top", box_size, at, color, hit_points)
	if not (_is_l() or _style.contains("chamfer")):
		return roof
	# Atap mengikuti denah: prisma setebal 0,4 m
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := Geometry2D.triangulate_polygon(poly)
	for t in range(0, tris.size(), 3):
		var a := poly[tris[t]]
		var b := poly[tris[t + 1]]
		var c := poly[tris[t + 2]]
		if (b - a).cross(c - a) < 0.0:
			var swap := b
			b = c
			c = swap
		st.set_normal(Vector3.UP)
		for p: Vector2 in [a, b, c]:
			st.add_vertex(Vector3(p.x, 0.2, p.y))
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var n := Vector2(b.y - a.y, a.x - b.x).normalized()
		st.set_normal(Vector3(n.x, 0, n.y))
		var q := [Vector3(a.x, 0.2, a.y), Vector3(a.x, -0.2, a.y), Vector3(b.x, -0.2, b.y), Vector3(b.x, 0.2, b.y)]
		for k: int in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(q[k])
	var mesh := st.commit()
	roof.node.mesh = mesh
	return roof


func rebuild() -> void:
	build(_size, _style, _color)


func _clear() -> void:
	_segments.clear()
	_window_xforms.clear()
	_windows_mm = null
	_intact = null
	for c in get_children():
		remove_child(c)
		c.queue_free()


func _add_segment(kind: String, sz: Vector3, at: Vector3, color: Color, hit_points: float, basis_local: Basis = Basis.IDENTITY) -> Segment:
	var seg := Segment.new()
	seg.kind = kind
	seg.center = at
	seg.extent = sz
	seg.basis = basis_local
	seg.hp = hit_points
	seg.color = color
	seg.node = MeshInstance3D.new()
	var bm: BoxMesh = _box_cache.get(sz)
	if bm == null:
		bm = BoxMesh.new()
		bm.size = sz
		_box_cache[sz] = bm
	seg.node.mesh = bm
	seg.node.material_override = FX.make_mat(color)
	seg.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	seg.node.transform = Transform3D(basis_local, at)
	_set_range(seg.node, SEG_RANGE, SEG_MARGIN)
	add_child(seg.node)
	seg.shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	seg.shape.shape = box
	seg.shape.transform = Transform3D(basis_local, at)
	add_child(seg.shape)
	_segments.append(seg)
	return seg


func _set_range(gi: GeometryInstance3D, range_end: float, margin: float) -> void:
	gi.visibility_range_end = range_end
	gi.visibility_range_end_margin = margin


## Hanya mencatat transform; semua jendela digambar 1 MultiMesh per gedung.
func _add_windows(seg: Segment, fh: float, th: float) -> void:
	var width := seg.extent.x
	var count := clampi(int(width / 2.2), 1, 6)
	var win := Vector3(minf(1.1, width / count * 0.65), fh * 0.45, 0.06)
	for i in count:
		var off := (i + 0.5) * width / count - width * 0.5
		var at := seg.center + seg.basis * Vector3(off, 0, th * 0.5 + 0.02)
		seg.windows.append(_window_xforms.size())
		_window_xforms.append(Transform3D(seg.basis * Basis.from_scale(win), at))


func _build_window_mesh() -> void:
	if _window_xforms.is_empty():
		return
	if _glass_mat == null:
		var shader := Shader.new()
		shader.code = GLASS_SHADER
		_glass_mat = ShaderMaterial.new()
		_glass_mat.shader = shader
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	mesh.material = _glass_mat
	_windows_mm = MultiMesh.new()
	_windows_mm.transform_format = MultiMesh.TRANSFORM_3D
	_windows_mm.use_colors = true
	_windows_mm.mesh = mesh
	_windows_mm.instance_count = _window_xforms.size()
	for i in _window_xforms.size():
		_windows_mm.set_instance_transform(i, _window_xforms[i])
		var lit := 1.0 if posmod(i * 7919 + int(_size.x * 13.0 + _size.y * 7.0), 10) < 3 else 0.0
		_windows_mm.set_instance_color(i, Color(1.0, 1.0, 1.0, lit))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _windows_mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(mmi, DETAIL_RANGE, DETAIL_MARGIN)
	add_child(mmi)


# Gedung utuh digambar sebagai 1 mesh; segmen baru ditampilkan saat terkena hit.
func _build_intact_mesh() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var tools := {}
	for seg in _segments:
		if seg.kind != "facade":
			continue
		if not tools.has(seg.color):
			var fresh := SurfaceTool.new()
			fresh.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[seg.color] = fresh
		var st: SurfaceTool = tools[seg.color]
		st.append_from(seg.node.mesh, 0, seg.node.transform)
	if tools.is_empty():
		return
	var mesh := ArrayMesh.new()
	var index := 0
	for color: Color in tools:
		var tool_for_color: SurfaceTool = tools[color]
		tool_for_color.commit(mesh)
		mesh.surface_set_material(index, FX.make_mat(color))
		index += 1
	_intact = MeshInstance3D.new()
	_intact.mesh = mesh
	_intact.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(_intact, SEG_RANGE, SEG_MARGIN)
	add_child(_intact)
	for seg in _segments:
		if seg.kind == "facade" or seg.kind == "core":
			seg.node.visible = false


func _reveal_segments() -> void:
	if _intact == null:
		return
	_intact.queue_free()
	_intact = null
	for seg in _segments:
		seg.node.visible = seg.alive


# Ruang lokal segmen (dinding chamfer diputar 45 derajat)
func _to_seg(p: Vector3, seg: Segment) -> Vector3:
	return seg.basis.inverse() * (p - seg.center)


func _closest_on_segment(p: Vector3, seg: Segment) -> Vector3:
	var half := seg.extent * 0.5
	return seg.center + seg.basis * _to_seg(p, seg).clamp(-half, half)


func _dist_to_segment(p: Vector3, seg: Segment) -> float:
	return p.distance_to(_closest_on_segment(p, seg))


func get_blast_distance(pos: Vector3) -> float:
	var p := to_local(pos)
	var seg := _nearest_segment(p, true)
	if seg != null:
		return _dist_to_segment(p, seg)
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
	_reveal_segments()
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


## Mengembalikan 1 bila gedung terkena ledakan, 0 bila diabaikan.
func on_blast_hit(blast_origin: Vector3, force: float, damage: float = 100.0) -> int:
	if destroyed or damage <= 0.0 or not is_inside_tree():
		return 0
	var local := to_local(blast_origin)
	var near := _nearest_segment(local, true)
	var hit_local := _closest_on_segment(local, near) if near != null else local
	var hit_pos := to_global(hit_local)
	var away := global_position + Vector3.UP * _size.y * 0.5 - blast_origin
	var impulse := away.normalized() * clampf(force * 0.3, 0.0, 6.0)
	var result := apply_drone_impact(damage, hit_pos, impulse, "payload")
	if not result.get("hit", false):
		return 0
	_char_segments(hit_local, 3.0 + clampf(damage / 40.0, 0.0, 4.0))
	_add_cracks(hit_local)
	call_deferred("_blast_effects", hit_pos, bool(result.get("destroyed", false)))
	return 1


func _char_segments(p: Vector3, reach: float) -> void:
	for seg in _segments:
		if not seg.alive or seg.kind == "core" or _dist_to_segment(p, seg) > reach:
			continue
		seg.hits = mini(seg.hits + 2, 8)
		var soot := seg.color.lerp(Color(0.08, 0.07, 0.06), minf(seg.hits * 0.1, 0.75))
		seg.node.material_override = FX.make_mat(soot)


## Retakan zig-zag di sisi luar segmen terdekat yang masih berdiri.
func _add_cracks(p: Vector3) -> void:
	var seg := _nearest_segment(p, false)
	if seg == null or seg.kind != "facade":
		return
	var half := seg.extent * 0.5
	var local := _to_seg(p, seg).clamp(-half, half)
	var u := local.x
	var v := local.y
	for i in 4:
		if _cracks >= MAX_CRACKS:
			return
		_cracks += 1
		var angle := randf_range(0.5, 1.2) * (1.0 if i % 2 == 0 else -1.0)
		var length := randf_range(0.5, 1.0)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.07, length, 0.03)
		mi.mesh = bm
		mi.position = Vector3(clampf(u + sin(angle) * 0.25, -half.x * 0.9, half.x * 0.9), clampf(v, -half.y * 0.8, half.y * 0.8), half.z + 0.06)
		mi.rotation.z = angle
		mi.material_override = FX.make_mat(Color(0.05, 0.045, 0.04))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_set_range(mi, DETAIL_RANGE, DETAIL_MARGIN)
		seg.node.add_child(mi)
		u += sin(angle) * length * 0.6
		v += cos(angle) * length * 0.6


func _blast_effects(hit_pos: Vector3, killed: bool) -> void:
	var parent := get_parent()
	if parent == null or not is_inside_tree():
		return
	var outward := hit_pos - global_position
	outward.y = 0.0
	outward = outward.normalized() if outward.length() > 0.1 else Vector3.FORWARD
	FX.spawn_target_blast(parent, hit_pos + outward * 0.5, "building", 1.0 if killed else 0.6)
	FX.spawn_scorch_decal(parent, Vector3(hit_pos.x, global_position.y, hit_pos.z) + outward * 1.2, 3.5 if killed else 2.2)
	for i in 6:
		var spread := Vector3(randf_range(-1, 1), randf_range(0.0, 1.0), randf_range(-1, 1))
		var sz := Vector3(randf_range(0.15, 0.45), randf_range(0.12, 0.3), randf_range(0.15, 0.4))
		FX.spawn_debris(parent, hit_pos + outward * 0.6, sz, _color.darkened(randf_range(0.2, 0.6)), (outward * 3.0 + spread * 2.0), randf_range(4.0, 6.0))
	if killed:
		FX.spawn_smoke_column(parent, global_position + Vector3.UP * 1.5, 10.0, 1.6)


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


## Bekas hangus bertepi lembut; material dibagi pakai, ikut hilang bersama segmennya.
func _add_scar(p: Vector3, seg: Segment) -> void:
	if _scars >= 14 or seg.kind == "core":
		return
	_scars += 1
	var half := seg.extent * 0.5
	var local := _to_seg(p, seg).clamp(-half, half)
	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * randf_range(1.2, 2.0)
	mi.mesh = quad
	mi.material_override = FX.soot_material()
	if seg.kind == "facade":
		mi.position = Vector3(local.x, local.y, half.z + 0.05)
		mi.rotation.z = randf() * TAU
	else:
		mi.position = Vector3(local.x, half.y + 0.05, local.z)
		mi.rotation.x = -PI / 2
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
		if extent.x > 0.0 and center.x * center.x + center.z * center.z > 0.0:
			off = _wall_offset(center, off)
		var sz := Vector3(randf_range(0.25, 0.8), randf_range(0.2, 0.6), randf_range(0.25, 0.6))
		var vel := (center + off - hit_local).normalized() * randf_range(1.0, 4.0) + push * 0.4
		var at := to_global(center + off)
		FX.spawn_debris(get_parent(), at, sz, _color.darkened(randf() * 0.4), global_transform.basis * vel, randf_range(5.0, 8.0))
	FX.spawn_smoke_puff(get_parent(), to_global(center), Color(0.65, 0.62, 0.57, 0.75))


# Serpihan dinding menyebar sepanjang arah dinding, bukan selalu sumbu X
func _wall_offset(center: Vector3, off: Vector3) -> Vector3:
	for seg in _segments:
		if seg.center.is_equal_approx(center):
			return seg.basis * off
	return off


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
	_intact = null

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
	FX.play_sound(get_tree(), "large", 0.9)
	FX.spawn_scorch_decal(get_parent(), global_position, maxf(_size.x, _size.z) * 0.7)
