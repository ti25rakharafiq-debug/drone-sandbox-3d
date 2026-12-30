class_name V611Polish
extends RefCounted
## Polish Akun 11: karbon anyaman, halo LED, percikan, dan cincin debu. Semua cache dibuat 1x.

const CARBON_PX := 256
const TOW_PX := 16
const FAR_CLIP := 1000.0

static var _carbon: StandardMaterial3D = null
static var _glow: ImageTexture = null
static var _spark_mesh: BoxMesh = null
static var _spark_ramp: Gradient = null
static var _dust_mesh: QuadMesh = null
static var _dust_ramp: Gradient = null


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null or not world_root.is_inside_tree():
		return
	for child in world_root.get_children():
		if str(child.name).begins_with("V6_11_"):
			child.queue_free()
	carbon_material()
	glow_texture()
	for rig in world_root.get_tree().get_nodes_in_group("camera_rig"):
		for sub in rig.get_children():
			if sub is Camera3D:
				sub.far = FAR_CLIP


static func _texture(data: PackedByteArray, is_normal: bool) -> ImageTexture:
	var img := Image.create_from_data(CARBON_PX, CARBON_PX, false, Image.FORMAT_RGB8, data)
	img.generate_mipmaps(is_normal)
	return ImageTexture.create_from_image(img)


## Twill 2x2 prosedural 256px: albedo, normal, roughness. Triplanar agar rapat di semua sisi.
static func carbon_material() -> StandardMaterial3D:
	if _carbon != null:
		return _carbon
	var albedo := PackedByteArray()
	var normal := PackedByteArray()
	var rough := PackedByteArray()
	albedo.resize(CARBON_PX * CARBON_PX * 3)
	normal.resize(CARBON_PX * CARBON_PX * 3)
	rough.resize(CARBON_PX * CARBON_PX * 3)
	var at := 0
	for y in CARBON_PX:
		for x in CARBON_PX:
			var warp: bool = (int(x / float(TOW_PX)) + int(y / float(TOW_PX))) % 4 < 2
			var across: int = x % TOW_PX if warp else y % TOW_PX
			var f: float = (float(across) + 0.5) / float(TOW_PX)
			var hump: float = sin(PI * f)
			var fiber: float = 0.018 if across % 3 == 0 else 0.0
			var shade: float = (0.15 if warp else 0.085) * (0.55 + 0.6 * hump) + fiber
			var tilt: float = -cos(PI * f) * 0.55
			var nx: float = tilt if warp else 0.0
			var ny: float = 0.0 if warp else tilt
			var nz: float = sqrt(1.0 - nx * nx - ny * ny)
			var gloss := int((0.5 - 0.22 * hump) * 255.0)
			albedo[at] = int(shade * 255.0)
			albedo[at + 1] = int(shade * 262.0)
			albedo[at + 2] = int(shade * 280.0)
			normal[at] = int((nx * 0.5 + 0.5) * 255.0)
			normal[at + 1] = int((ny * 0.5 + 0.5) * 255.0)
			normal[at + 2] = int((nz * 0.5 + 0.5) * 255.0)
			rough[at] = gloss
			rough[at + 1] = gloss
			rough[at + 2] = gloss
			at += 3
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _texture(albedo, false)
	mat.metallic = 0.35
	mat.roughness = 1.0
	mat.roughness_texture = _texture(rough, false)
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.normal_enabled = true
	mat.normal_texture = _texture(normal, true)
	mat.normal_scale = 0.7
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3.ONE * 22.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_carbon = mat
	return _carbon


static func glow_texture() -> ImageTexture:
	if _glow != null:
		return _glow
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			var d: float = Vector2(x - 15.5, y - 15.5).length() / 16.0
			var a: float = clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a * a))
	img.generate_mipmaps()
	_glow = ImageTexture.create_from_image(img)
	return _glow


## Bloom tipis tanpa post-process: satu billboard aditif kecil per LED.
static func led_halo(at: Vector3, tint: Color) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(0.032, 0.032)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.albedo_texture = glow_texture()
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.45)
	var halo := MeshInstance3D.new()
	halo.mesh = quad
	halo.material_override = mat
	halo.position = at
	return halo


static func _particle_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	return mat


## Percikan garis tajam searah gerak, maksimum 18 partikel sekali tembak.
static func spawn_sparks(parent: Node3D, radius: float, tint: Color) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	if _spark_mesh == null:
		_spark_mesh = BoxMesh.new()
		_spark_mesh.size = Vector3(0.03, 0.42, 0.03)
		var mat := _particle_material()
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_spark_mesh.material = mat
		_spark_ramp = Gradient.new()
		_spark_ramp.set_color(0, Color(1.0, 0.98, 0.85, 1.0))
		_spark_ramp.set_color(1, Color(1.0, 0.35, 0.05, 0.0))
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = clampi(int(radius * 3.0), 8, 18)
	p.lifetime = 0.55
	p.mesh = _spark_mesh
	p.color = tint.lerp(Color.WHITE, 0.45)
	p.color_ramp = _spark_ramp
	p.direction = Vector3.UP
	p.spread = 95.0
	p.initial_velocity_min = radius * 2.5
	p.initial_velocity_max = radius * 4.5
	p.gravity = Vector3(0.0, -18.0, 0.0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.3
	p.set_particle_flag(CPUParticles3D.PARTICLE_FLAG_ALIGN_Y_TO_VELOCITY, true)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(p)
	p.emitting = true
	p.get_tree().create_timer(1.0).timeout.connect(p.queue_free)


## Cincin debu menyapu tanah, maksimum 2 sekaligus.
static func spawn_dust_ring(parent: Node, pos: Vector3, radius: float) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	if parent.get_tree().get_nodes_in_group("v6_11_dust").size() >= 2:
		return
	if _dust_mesh == null:
		_dust_mesh = QuadMesh.new()
		_dust_mesh.size = Vector2(1.0, 1.0)
		var mat := _particle_material()
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mat.albedo_texture = glow_texture()
		_dust_mesh.material = mat
		_dust_ramp = Gradient.new()
		_dust_ramp.set_color(0, Color(0.55, 0.47, 0.36, 0.85))
		_dust_ramp.set_color(1, Color(0.55, 0.47, 0.36, 0.0))
	var p := CPUParticles3D.new()
	p.add_to_group("v6_11_dust")
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 14
	p.lifetime = 0.9
	p.mesh = _dust_mesh
	p.color_ramp = _dust_ramp
	p.direction = Vector3.RIGHT
	p.spread = 180.0
	p.flatness = 1.0
	p.initial_velocity_min = radius * 2.0
	p.initial_velocity_max = radius * 2.6
	p.damping_min = radius * 2.0
	p.damping_max = radius * 2.4
	p.gravity = Vector3.ZERO
	p.scale_amount_min = radius * 0.35
	p.scale_amount_max = radius * 0.6
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.top_level = true
	p.position = pos + Vector3.UP * 0.35
	parent.add_child(p)
	p.emitting = true
	parent.get_tree().create_timer(1.4).timeout.connect(p.queue_free)
