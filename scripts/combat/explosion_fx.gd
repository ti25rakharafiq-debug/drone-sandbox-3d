class_name ExplosionFx
extends Node3D
## Ledakan prosedural tanpa tekstur eksternal.

const SELF_PATH := "res://scripts/combat/explosion_fx.gd"
const LAYER_DEBRIS := 64
const MAX_DEBRIS := 48
const COLOR_STEP := 1.0 / 32.0

## Material dibagi pakai antar semua objek. JANGAN diubah langsung; duplicate() dulu.
static var _mat_cache: Dictionary = {}
static var _particle_mats: Dictionary = {}

var blast_radius: float = 4.0
var cookoff: bool = false


static func spawn(parent: Node, pos: Vector3, radius: float = 4.0, is_cookoff: bool = false) -> Node3D:
    var fx: Node3D = load(SELF_PATH).new()
    fx.set("blast_radius", radius)
    fx.set("cookoff", is_cookoff)
    fx.top_level = true
    fx.position = pos
    parent.add_child(fx)
    return fx


static func spawn_smoke_puff(parent: Node, pos: Vector3, color: Color) -> void:
    if not is_instance_valid(parent) or not parent.is_inside_tree():
        return
    var p := make_particles(14, 1.6, 0.45, color, false)
    p.one_shot = true
    p.explosiveness = 0.85
    p.direction = Vector3.UP
    p.spread = 70.0
    p.initial_velocity_min = 0.6
    p.initial_velocity_max = 2.2
    p.gravity = Vector3(0, 0.6, 0)
    p.top_level = true
    p.position = pos
    parent.add_child(p)
    p.emitting = true
    parent.get_tree().create_timer(2.2).timeout.connect(p.queue_free)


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


static func make_particles(amount: int, lifetime: float, size: float, color: Color, emissive: bool) -> CPUParticles3D:
    var p := CPUParticles3D.new()
    p.emitting = false
    p.amount = amount
    p.lifetime = lifetime
    var mesh := SphereMesh.new()
    mesh.radius = size
    mesh.height = size * 2.0
    mesh.radial_segments = 6
    mesh.rings = 3
    mesh.material = _particle_mat(emissive)
    p.mesh = mesh
    p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    var grad := Gradient.new()
    grad.set_color(0, color)
    grad.set_color(1, Color(color.r, color.g, color.b, 0.0))
    p.color_ramp = grad
    p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
    p.emission_sphere_radius = size
    p.scale_amount_min = 0.6
    p.scale_amount_max = 1.4
    return p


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
    var bm := BoxMesh.new()
    bm.size = size
    mi.mesh = bm
    mi.material_override = make_mat(color)
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    body.add_child(mi)
    var cs := CollisionShape3D.new()
    var shape := BoxShape3D.new()
    shape.size = size
    cs.shape = shape
    body.add_child(cs)
    body.top_level = true
    body.position = pos
    body.linear_velocity = velocity
    body.angular_velocity = Vector3(randf_range(-8, 8), randf_range(-8, 8), randf_range(-8, 8))
    parent.add_child(body)
    tree.create_timer(life).timeout.connect(body.queue_free)
    return body


func _ready() -> void:
    # Ditunda agar aman bila dipicu dari callback fisika
    call_deferred("_burst")


func _burst() -> void:
    _fireball()
    _shockwave()
    _flash()
    _particles()
    _throw_debris()
    get_tree().call_group("procedural_audio", "play_explosion", clampf(blast_radius / 5.0, 0.3, 1.8))
    get_tree().create_timer(9.0).timeout.connect(queue_free)


func _fireball() -> void:
    var mi := MeshInstance3D.new()
    var sm := SphereMesh.new()
    sm.radius = 1.0
    sm.height = 2.0
    sm.radial_segments = 16
    sm.rings = 8
    mi.mesh = sm
    var mat := make_mat(Color(1.0, 0.95, 0.4, 0.95), true, true).duplicate() as StandardMaterial3D
    mi.material_override = mat
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    mi.scale = Vector3.ONE * 0.2
    add_child(mi)
    var tw := create_tween()
    tw.tween_property(mi, "scale", Vector3.ONE * blast_radius * 0.7, 0.35).set_ease(Tween.EASE_OUT)
    var tc := create_tween()
    for c in [Color(1.0, 0.55, 0.05, 0.9), Color(0.8, 0.1, 0.02, 0.6), Color(0.25, 0.02, 0.0, 0.0)]:
        tc.tween_property(mat, "albedo_color", c, 0.22)
        tc.parallel().tween_property(mat, "emission", c, 0.22)
    tc.tween_callback(mi.queue_free)


func _shockwave() -> void:
    var mi := MeshInstance3D.new()
    var tm := TorusMesh.new()
    tm.inner_radius = 0.85
    tm.outer_radius = 1.0
    mi.mesh = tm
    var mat := make_mat(Color(1.0, 0.85, 0.6, 0.7), true, true).duplicate() as StandardMaterial3D
    mi.material_override = mat
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    mi.scale = Vector3(0.2, 0.15, 0.2)
    add_child(mi)
    var tw := create_tween().set_parallel(true)
    tw.tween_property(mi, "scale", Vector3(blast_radius * 1.6, 0.15, blast_radius * 1.6), 0.5)
    tw.tween_property(mat, "albedo_color:a", 0.0, 0.5)
    tw.chain().tween_callback(mi.queue_free)


func _flash() -> void:
    var light := OmniLight3D.new()
    light.light_color = Color(1.0, 0.65, 0.25)
    light.light_energy = 8.0
    light.omni_range = minf(blast_radius * 2.5, 24.0)
    light.position.y = 1.0
    add_child(light)
    var tw := create_tween()
    tw.tween_property(light, "light_energy", 0.0, 0.45)
    tw.tween_callback(light.queue_free)


func _particles() -> void:
    var fire := make_particles(24, 0.7, blast_radius * 0.09, Color(1.0, 0.5, 0.05), true)
    fire.one_shot = true
    fire.explosiveness = 1.0
    fire.spread = 180.0
    fire.initial_velocity_min = blast_radius * 1.0
    fire.initial_velocity_max = blast_radius * 2.5
    fire.damping_min = 6.0
    fire.damping_max = 10.0
    add_child(fire)
    fire.emitting = true

    var dark := 0.12 if cookoff else 0.38
    var smoke := make_particles(28, 4.0, blast_radius * 0.14, Color(dark, dark, dark, 0.8), false)
    smoke.one_shot = true
    smoke.explosiveness = 0.55
    smoke.direction = Vector3.UP
    smoke.spread = 25.0
    smoke.initial_velocity_min = 1.0
    smoke.initial_velocity_max = blast_radius * 0.9
    smoke.gravity = Vector3(0, 0.8, 0)
    smoke.damping_min = 0.6
    smoke.damping_max = 1.4
    add_child(smoke)
    smoke.emitting = true


func _throw_debris() -> void:
    var count := 16 if cookoff else clampi(int(blast_radius * 2.0), 4, 12)
    for i in count:
        var dir := Vector3(randf_range(-1, 1), randf_range(0.4, 1.4), randf_range(-1, 1)).normalized()
        var sz := Vector3(randf_range(0.08, 0.45), randf_range(0.05, 0.18), randf_range(0.08, 0.3))
        var col := Color(0.12, 0.11, 0.1).lerp(Color(0.35, 0.36, 0.3), randf())
        spawn_debris(self, global_position + dir * 0.6, sz, col, dir * randf_range(5.0, 7.0 + blast_radius), randf_range(5.0, 8.0))
