class_name ExplosionFx
extends Node3D
## Ledakan prosedural tanpa tekstur eksternal.

const SELF_PATH := "res://scripts/combat/explosion_fx.gd"
const Polish = preload("res://scripts/visuals/v6_11_polish.gd")
const LAYER_DEBRIS := 64
const MAX_DEBRIS := 12
const COLOR_STEP := 1.0 / 32.0
const MAX_TARGET_BLASTS := 5
const MAX_FLASHES := 1
const MAX_DECALS := 6
const MAX_SMOKE_COLUMNS := 2
const DECAL_LIFETIME := 60.0
## radius, warna api, kegelapan asap, jumlah bara
const BLAST_KINDS := {
	"drone": {"radius": 3.0, "fire": Color(1.0, 0.6, 0.15), "smoke": 0.22, "embers": 16},
	"npc": {"radius": 1.6, "fire": Color(0.85, 0.65, 0.35), "smoke": 0.45, "embers": 6},
	"animal": {"radius": 1.6, "fire": Color(0.8, 0.6, 0.35), "smoke": 0.45, "embers": 6},
	"vehicle": {"radius": 4.5, "fire": Color(1.0, 0.5, 0.06), "smoke": 0.14, "embers": 22},
	"tank": {"radius": 7.0, "fire": Color(1.0, 0.45, 0.04), "smoke": 0.06, "embers": 32},
	"building": {"radius": 6.0, "fire": Color(1.0, 0.55, 0.15), "smoke": 0.4, "embers": 20},
	"ground": {"radius": 4.0, "fire": Color(0.95, 0.55, 0.15), "smoke": 0.3, "embers": 14},
	"medium": {"radius": 4.0, "fire": Color(1.0, 0.55, 0.1), "smoke": 0.22, "embers": 18},
	"aircraft": {"radius": 5.5, "fire": Color(1.0, 0.62, 0.08), "smoke": 0.12, "embers": 26},
	"boat": {"radius": 4.5, "fire": Color(1.0, 0.5, 0.07), "smoke": 0.05, "embers": 18, "puffs": 26},
}

## Material dibagi pakai antar semua objek. JANGAN diubah langsung; duplicate() dulu.
static var _mat_cache: Dictionary = {}
static var _particle_mats: Dictionary = {}
const TEX_SIZE := 128
static var _soft_tex: ImageTexture
static var _soft_mats: Dictionary = {}
static var _soft_quad: QuadMesh
static var _v37_quads: Dictionary = {}
static var _scorch_mesh: PlaneMesh
static var _scorch_mat: StandardMaterial3D
static var _ring_mesh: TorusMesh
static var _self_script: Script
static var _grad_cache: Dictionary = {}
static var _debris_mesh: BoxMesh
static var _debris_shapes: Dictionary = {}

var blast_radius: float = 4.0
var cookoff: bool = false


static func spawn(parent: Node, pos: Vector3, radius: float = 4.0, is_cookoff: bool = false) -> Node3D:
	if _self_script == null:
		_self_script = load(SELF_PATH)
	var fx: Node3D = _self_script.new()
	fx.set("blast_radius", radius)
	fx.set("cookoff", is_cookoff)
	fx.top_level = true
	fx.position = pos
	parent.add_child(fx)
	return fx


static func spawn_smoke_puff(parent: Node, pos: Vector3, color: Color) -> void:
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		return
	var p := make_particles(14, 1.6, 0.45, color, false, false)
	p.one_shot = true
	p.explosiveness = 0.85
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 2.2
	p.gravity = Vector3(0, 0.6, 0)
	soften(p, 0.45, false)
	p.top_level = true
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	parent.get_tree().create_timer(2.2).timeout.connect(p.queue_free)


static func _v40_flash_ok(node: Node, pos: Vector3) -> bool:
	if not node.is_inside_tree():
		return false
	var cam: Camera3D = node.get_viewport().get_camera_3d()
	return cam != null and cam.global_position.distance_squared_to(pos) <= 55.0 * 55.0


static func make_mat(color: Color, emissive: bool = false, transparent: bool = false) -> StandardMaterial3D:
	# Warna dikuantisasi agar warna acak (puing) tidak menambah material tanpa batas
	var q := Color(snappedf(color.r, COLOR_STEP), snappedf(color.g, COLOR_STEP), snappedf(color.b, COLOR_STEP), snappedf(color.a, COLOR_STEP))
	var key := "%s|%d|%d" % [q.to_html(true), int(emissive), int(transparent)]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = q
	m.roughness = 0.85
	if emissive:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.emission_enabled = true
		m.emission = q
		m.emission_energy_multiplier = 2.0
	if transparent:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_cache[key] = m
	return m


static func _particle_mat(emissive: bool) -> StandardMaterial3D:
	if _particle_mats.has(emissive):
		return _particle_mats[emissive]
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if emissive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_particle_mats[emissive] = mat
	return mat


static func make_particles(amount: int, lifetime: float, size: float, color: Color, emissive: bool, with_mesh: bool = true) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.amount = amount
	p.lifetime = lifetime
	if with_mesh:
		var mesh := SphereMesh.new()
		mesh.radius = size
		mesh.height = size * 2.0
		mesh.radial_segments = 6
		mesh.rings = 3
		mesh.material = _particle_mat(emissive)
		p.mesh = mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := Color(snappedf(color.r, COLOR_STEP), snappedf(color.g, COLOR_STEP), snappedf(color.b, COLOR_STEP), snappedf(color.a, COLOR_STEP))
	var gkey := q.to_html(true)
	if not _grad_cache.has(gkey):
		var grad := Gradient.new()
		grad.set_color(0, q)
		grad.set_color(1, Color(q.r, q.g, q.b, 0.0))
		_grad_cache[gkey] = grad
	p.color_ramp = _grad_cache[gkey]
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = size
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	return p


## Glow/asap radial putih dengan tepi pudar bergerigi halus. Dibuat sekali.
static func soft_texture() -> ImageTexture:
	if _soft_tex != null:
		return _soft_tex
	var noise := FastNoiseLite.new()
	noise.seed = 4711
	noise.frequency = 0.0425
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	var half := TEX_SIZE * 0.5
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var d := Vector2(x + 0.5 - half, y + 0.5 - half).length() / half
			var lump := noise.get_noise_2d(x, y)
			var a := 1.0 - smoothstep(0.25, 1.0, d - lump * 0.22 * d)
			a *= clampf(0.88 + lump * 0.35, 0.0, 1.0) * (1.0 - smoothstep(0.86, 1.0, d))
			img.set_pixel(x, y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	_soft_tex = ImageTexture.create_from_image(img)
	return _soft_tex


## mode: 0 partikel asap, 1 partikel api (aditif), 2 billboard api, 3 billboard asap/debu.
## Dibagi pakai; duplicate() dulu sebelum di-tween.
static func _soft_mat(mode: int) -> StandardMaterial3D:
	if _soft_mats.has(mode):
		return _soft_mats[mode]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = soft_texture()
	m.billboard_keep_scale = true
	if mode < 2:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.vertex_color_use_as_albedo = true
	else:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	if mode == 1 or mode == 2:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_soft_mats[mode] = m
	return m


## Ubah partikel dari make_particles (bola segi-6) menjadi billboard lembut.
static func soften(p: CPUParticles3D, size: float, emissive: bool) -> void:
	p.mesh = _v37_quad(size, emissive)
	p.angle_min = 0.0
	p.angle_max = 360.0


## Quad dibagi pakai per ukuran (dibulatkan 0.01) dan jenis. Jangan diubah langsung.
static func _v37_quad(size: float, emissive: bool) -> QuadMesh:
	var step: int = maxi(roundi(size * 100.0), 1)
	var key: int = step * 2 + int(emissive)
	if _v37_quads.has(key):
		return _v37_quads[key]
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * (float(step) * 0.01) * 2.6
	quad.material = _soft_mat(1 if emissive else 0)
	if _v37_quads.size() < 128:
		_v37_quads[key] = quad
	return quad


static func _billboard(parent: Node3D, mode: int, color: Color, at: Vector3) -> MeshInstance3D:
	if _soft_quad == null:
		_soft_quad = QuadMesh.new()
		_soft_quad.size = Vector2(2, 2)
	var mi := MeshInstance3D.new()
	mi.mesh = _soft_quad
	var mat := _soft_mat(mode).duplicate() as StandardMaterial3D
	mat.albedo_color = color
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	parent.add_child(mi)
	return mi


## Material jelaga bertepi lembut, satu untuk semua decal dan bekas tembakan.
static func soot_material() -> StandardMaterial3D:
	if _scorch_mat == null:
		_scorch_mat = StandardMaterial3D.new()
		_scorch_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_scorch_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_scorch_mat.albedo_texture = soft_texture()
		_scorch_mat.albedo_color = Color(0.035, 0.028, 0.022, 0.88)
	return _scorch_mat


static func spawn_debris(parent: Node, pos: Vector3, size: Vector3, color: Color, velocity: Vector3, life: float) -> RigidBody3D:
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		return null
	var tree := parent.get_tree()
	var old := tree.get_nodes_in_group("combat_debris")
	var excess := old.size() - MAX_DEBRIS + 1
	for node in old:
		if excess <= 0:
			break
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			node.remove_from_group("combat_debris")
			node.queue_free()
			excess -= 1
	var body := RigidBody3D.new()
	body.collision_layer = LAYER_DEBRIS
	body.collision_mask = 1 | 4
	body.mass = maxf(0.2, size.x * size.y * size.z)
	body.add_to_group("combat_debris")
	var mi := MeshInstance3D.new()
	if _debris_mesh == null:
		_debris_mesh = BoxMesh.new()
	mi.mesh = _debris_mesh
	mi.scale = size
	mi.material_override = make_mat(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var skey := size.snapped(Vector3.ONE * 0.1).max(Vector3.ONE * 0.1)
	var shape: BoxShape3D = _debris_shapes.get(skey)
	if shape == null:
		shape = BoxShape3D.new()
		shape.size = skey
		if _debris_shapes.size() < 256:
			_debris_shapes[skey] = shape
	cs.shape = shape
	body.add_child(cs)
	body.top_level = true
	body.position = pos
	body.linear_velocity = velocity
	body.angular_velocity = Vector3(randf_range(-8, 8), randf_range(-8, 8), randf_range(-8, 8))
	parent.add_child(body)
	tree.create_timer(life).timeout.connect(body.queue_free)
	return body


static func spawn_target_blast(parent: Node, pos: Vector3, kind: String = "medium", scale_f: float = 1.0) -> void:
	if not is_instance_valid(parent) or parent.is_queued_for_deletion() or not parent.is_inside_tree():
		return
	var cfg: Dictionary = BLAST_KINDS.get(kind, BLAST_KINDS["medium"])
	var radius: float = float(cfg["radius"]) * clampf(scale_f, 0.2, 4.0)
	var fire_color: Color = cfg["fire"]
	var dark: float = cfg["smoke"]
	var tree := parent.get_tree()
	_trim_group(tree, "target_blast_fx", MAX_TARGET_BLASTS)

	var holder := Node3D.new()
	holder.add_to_group("target_blast_fx")
	holder.top_level = true
	holder.position = pos
	parent.add_child(holder)

	# Kilat: dibatasi agar rentetan ledakan tidak membebani iGPU / HP
	if tree.get_nodes_in_group("blast_flash").size() < MAX_FLASHES and _v39_near(parent, pos) and _v40_flash_ok(parent, pos):
		var light := OmniLight3D.new()
		light.add_to_group("blast_flash")
		light.light_color = Color(1.0, 0.7, 0.35)
		light.light_energy = 10.0
		light.omni_range = minf(radius * 3.0, 24.0)
		light.position.y = 1.0
		holder.add_child(light)
		var lt := light.create_tween()
		lt.tween_property(light, "light_energy", 0.0, 0.25).set_ease(Tween.EASE_OUT)
		lt.tween_callback(light.queue_free)

	_ring(holder, radius)
	_core_ball(holder, radius * 0.55, Color(1.0, 0.93, 0.62, 1.0), 0.25)
	_core_ball(holder, radius * 0.95, Color(fire_color.r, fire_color.g, fire_color.b, 0.85), 0.55)

	var embers := make_particles(int(cfg["embers"]), 1.1, clampf(radius * 0.025, 0.04, 0.16), fire_color, true, false)
	embers.one_shot = true
	embers.explosiveness = 1.0
	embers.direction = Vector3.UP
	embers.spread = 85.0
	embers.initial_velocity_min = radius * 1.2
	embers.initial_velocity_max = radius * 2.8
	embers.gravity = Vector3(0, -14.0, 0)
	soften(embers, clampf(radius * 0.03, 0.05, 0.18), true)
	holder.add_child(embers)
	embers.emitting = true

	if _v39_near(parent, pos):
		Polish.spawn_sparks(holder, radius, fire_color)

	var gray := dark + 0.12
	var smoke := make_particles(int(cfg.get("puffs", 16)), 3.2, radius * 0.16, Color(gray, gray, gray, 0.75), false, false)
	soften(smoke, radius * 0.2, false)
	smoke.one_shot = true
	smoke.explosiveness = 0.7
	smoke.direction = Vector3.UP
	smoke.spread = 45.0
	smoke.initial_velocity_min = 0.8
	smoke.initial_velocity_max = radius * 0.8
	smoke.gravity = Vector3(0.2, 0.9, 0)
	smoke.damping_min = 0.8
	smoke.damping_max = 1.8
	holder.add_child(smoke)
	smoke.emitting = true

	var life := holder.create_tween()
	life.tween_interval(4.0)
	life.tween_callback(holder.queue_free)


static func _v39_near(from: Node, pos: Vector3) -> bool:
	var cam := from.get_viewport().get_camera_3d()
	return cam != null and cam.global_position.distance_squared_to(pos) <= 55.0 * 55.0


static func spawn_scorch_decal(parent: Node, pos: Vector3, radius: float = 3.0) -> void:
	if not is_instance_valid(parent) or not parent.is_inside_tree():
		return
	var tree := parent.get_tree()
	_trim_group(tree, "scorch_decals", MAX_DECALS)
	# Bidang datar bertekstur (bukan Decal) agar jalan di renderer Compatibility juga
	if _scorch_mesh == null:
		_scorch_mesh = PlaneMesh.new()
		_scorch_mesh.size = Vector2(2, 2)
	var mi := MeshInstance3D.new()
	mi.mesh = _scorch_mesh
	mi.material_override = soot_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 260.0
	mi.add_to_group("scorch_decals")
	mi.top_level = true
	mi.position = pos + Vector3.UP * randf_range(0.05, 0.08)
	mi.rotation.y = randf() * TAU
	mi.scale = Vector3(radius * randf_range(1.05, 1.3), 1.0, radius * randf_range(1.05, 1.3))
	parent.add_child(mi)
	tree.create_timer(DECAL_LIFETIME).timeout.connect(mi.queue_free)


static func spawn_smoke_column(parent: Node, pos: Vector3, duration: float = 6.0, scale_f: float = 1.0) -> void:
	if not is_instance_valid(parent) or parent.is_queued_for_deletion() or not parent.is_inside_tree():
		return
	_trim_group(parent.get_tree(), "smoke_columns", MAX_SMOKE_COLUMNS)
	var s := clampf(scale_f, 0.3, 3.0)
	var p := make_particles(22, 4.0, 0.45 * s, Color(0.16, 0.15, 0.145, 0.8), false, false)
	soften(p, 0.6 * s, false)
	p.add_to_group("smoke_columns")
	p.direction = Vector3.UP
	p.spread = 12.0
	p.initial_velocity_min = 1.8 * s
	p.initial_velocity_max = 3.2 * s
	p.gravity = Vector3(0.35, 0.5, 0.1)
	p.scale_amount_min = 0.8
	p.scale_amount_max = 1.7
	p.top_level = true
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	var tw := p.create_tween()
	tw.tween_interval(maxf(duration, 0.1))
	tw.tween_callback(p.set_emitting.bind(false))
	tw.tween_interval(p.lifetime)
	tw.tween_callback(p.queue_free)


## Aman untuk kontrak audio lama (float) maupun baru (String kind).
static func play_sound(tree: SceneTree, kind: String, intensity: float) -> void:
	if tree == null:
		return
	for node in tree.get_nodes_in_group("procedural_audio"):
		if not node.has_method("play_explosion"):
			continue
		var wants_text := false
		for info in node.get_method_list():
			if info["name"] == "play_explosion":
				var args: Array = info["args"]
				wants_text = not args.is_empty() and int(args[0]["type"]) == TYPE_STRING
				break
		if wants_text:
			node.call("play_explosion", kind)
		else:
			node.call("play_explosion", intensity)


static func _trim_group(tree: SceneTree, group: String, cap: int) -> void:
	var nodes := tree.get_nodes_in_group(group)
	var excess := nodes.size() - cap + 1
	for node in nodes:
		if excess <= 0:
			break
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		node.remove_from_group(group)
		node.queue_free()
		excess -= 1


static func _ring(holder: Node3D, radius: float) -> void:
	if _ring_mesh == null:
		_ring_mesh = TorusMesh.new()
		_ring_mesh.inner_radius = 0.94
		_ring_mesh.outer_radius = 1.0
		_ring_mesh.rings = 32
		_ring_mesh.ring_segments = 4
	var mi := MeshInstance3D.new()
	mi.mesh = _ring_mesh
	var mat := make_mat(Color(1.0, 0.85, 0.6, 0.5), true, true).duplicate() as StandardMaterial3D
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.scale = Vector3(0.2, 0.08, 0.2)
	holder.add_child(mi)
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(radius * 1.7, 0.08, radius * 1.7), 0.45).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.45)
	tw.chain().tween_callback(mi.queue_free)


static func _core_ball(holder: Node3D, radius: float, color: Color, duration: float) -> void:
	var mi := _billboard(holder, 2, color, Vector3(0, radius * 0.45, 0))
	var mat := mi.material_override as StandardMaterial3D
	mi.scale = Vector3.ONE * radius * 0.3
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * radius, duration).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, duration).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(mi.queue_free)


func _ready() -> void:
	# Ditunda agar aman bila dipicu dari callback fisika
	call_deferred("_burst")


func _burst() -> void:
	if not is_inside_tree():
		return
	_fireball()
	_shockwave()
	_flash()
	_particles()
	_throw_debris()
	var sound_kind := "large" if blast_radius >= 6.0 else "medium"
	play_sound(get_tree(), sound_kind, clampf(blast_radius / 5.0, 0.3, 1.8))
	get_tree().create_timer(9.0).timeout.connect(queue_free)


func _fireball() -> void:
	var mi := _billboard(self, 2, Color(1.0, 0.92, 0.45, 1.0), Vector3(0, blast_radius * 0.25, 0))
	var mat := mi.material_override as StandardMaterial3D
	mi.scale = Vector3.ONE * 0.2
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * blast_radius * 1.05, 0.35).set_ease(Tween.EASE_OUT)
	var tc := mi.create_tween()
	for c: Color in [Color(1.0, 0.55, 0.05, 0.95), Color(0.85, 0.18, 0.02, 0.6), Color(0.25, 0.02, 0.0, 0.0)]:
		tc.tween_property(mat, "albedo_color", c, 0.22)
	tc.tween_callback(mi.queue_free)


func _shockwave() -> void:
	_ring(self, blast_radius * 0.95)


func _flash() -> void:
	if get_tree().get_nodes_in_group("blast_flash").size() >= MAX_FLASHES or not _v39_near(self, global_position) or not _v40_flash_ok(self, global_position):
		return
	var light := OmniLight3D.new()
	light.add_to_group("blast_flash")
	light.light_color = Color(1.0, 0.65, 0.25)
	light.light_energy = 8.0
	light.omni_range = minf(blast_radius * 2.5, 24.0)
	light.position.y = 1.0
	add_child(light)
	var tw := create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.45)
	tw.tween_callback(light.queue_free)


func _particles() -> void:
	var fire := make_particles(24, 0.7, blast_radius * 0.09, Color(1.0, 0.5, 0.05), true, false)
	fire.one_shot = true
	fire.explosiveness = 1.0
	fire.spread = 180.0
	fire.initial_velocity_min = blast_radius * 1.0
	fire.initial_velocity_max = blast_radius * 2.5
	fire.damping_min = 6.0
	fire.damping_max = 10.0
	soften(fire, blast_radius * 0.11, true)
	add_child(fire)
	fire.emitting = true
	if _v39_near(self, global_position):
		Polish.spawn_sparks(self, blast_radius, Color(1.0, 0.6, 0.15))

	var dark := 0.2 if cookoff else 0.46
	var smoke := make_particles(22, 4.0, blast_radius * 0.14, Color(dark, dark, dark, 0.8), false, false)
	smoke.one_shot = true
	smoke.explosiveness = 0.55
	smoke.direction = Vector3.UP
	smoke.spread = 25.0
	smoke.initial_velocity_min = 1.0
	smoke.initial_velocity_max = blast_radius * 0.9
	smoke.gravity = Vector3(0, 0.8, 0)
	smoke.damping_min = 0.6
	smoke.damping_max = 1.4
	soften(smoke, blast_radius * 0.18, false)
	add_child(smoke)
	smoke.emitting = true


func _throw_debris() -> void:
	var count := 16 if cookoff else clampi(int(blast_radius * 2.0), 4, 12)
	if get_tree().get_nodes_in_group("combat_debris").size() >= 12:
		count = mini(count, 4)
	for i in mini(count, MAX_DEBRIS):
		var dir := Vector3(randf_range(-1, 1), randf_range(0.4, 1.4), randf_range(-1, 1)).normalized()
		var sz := Vector3(randf_range(0.08, 0.45), randf_range(0.05, 0.18), randf_range(0.08, 0.3))
		var col := Color(0.12, 0.11, 0.1).lerp(Color(0.35, 0.36, 0.3), randf())
		spawn_debris(self, global_position + dir * 0.6, sz, col, dir * randf_range(5.0, 7.0 + blast_radius), randf_range(5.0, 8.0))
