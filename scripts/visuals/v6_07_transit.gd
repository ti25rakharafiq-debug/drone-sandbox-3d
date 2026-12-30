extends RefCounted
## V6.0 Akun 07: material, tekstur, dan fake AO transit. Idempotent.

const FOOT_SINK: float = 0.3
const TEX_SIZE: int = 256
const AO_NAME: String = "V6_07_FootAO"
const SYSTEMS: Array[String] = ["CityTramSystem", "ElevatedMonorailSystem"]

static var _tex: Dictionary = {}
static var _mats: Dictionary = {}


static func ground_y(terrain: Variant, world_seed: int, x: float, z: float, fallback: float) -> float:
	if typeof(terrain) == TYPE_OBJECT and terrain != null and terrain.has_method("sample_height"):
		return float(terrain.call("sample_height", x, z, world_seed))
	return fallback


# Titik terendah di bawah tapak dikurangi margin, agar tiang tidak melayang.
static func foot_y(terrain: Variant, world_seed: int, x: float, z: float, half: float, fallback: float) -> float:
	var low: float = ground_y(terrain, world_seed, x, z, fallback)
	for ox: float in [-half, half]:
		for oz: float in [-half, half]:
			low = minf(low, ground_y(terrain, world_seed, x + ox, z + oz, fallback))
	return low - FOOT_SINK


static func _to_texture(data: PackedByteArray, is_normal: bool) -> ImageTexture:
	var img: Image = Image.create_from_data(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGB8, data)
	img.generate_mipmaps(is_normal)
	return ImageTexture.create_from_image(img)


static func _ensure_textures() -> void:
	if _tex.has("albedo"):
		return
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 607
	var height: PackedFloat32Array = PackedFloat32Array()
	height.resize(TEX_SIZE * TEX_SIZE)
	for i: int in range(height.size()):
		height[i] = rng.randf()
	var albedo: PackedByteArray = PackedByteArray()
	var normal: PackedByteArray = PackedByteArray()
	var rough: PackedByteArray = PackedByteArray()
	var ribs: PackedByteArray = PackedByteArray()
	albedo.resize(TEX_SIZE * TEX_SIZE * 3)
	normal.resize(TEX_SIZE * TEX_SIZE * 3)
	rough.resize(TEX_SIZE * TEX_SIZE * 3)
	ribs.resize(TEX_SIZE * TEX_SIZE * 3)
	for y: int in range(TEX_SIZE):
		for x: int in range(TEX_SIZE):
			var i: int = y * TEX_SIZE + x
			var h: float = height[i]
			var dx: float = height[y * TEX_SIZE + (x + 1) % TEX_SIZE] - h
			var dy: float = height[((y + 1) % TEX_SIZE) * TEX_SIZE + x] - h
			var seam: bool = y < 3
			var tone: float = 0.62 if seam else 0.88 + h * 0.12
			var rib: float = 0.72 if (x % 32) < 5 else 0.94 + h * 0.06
			for c: int in range(3):
				albedo[i * 3 + c] = int(tone * 255.0)
				rough[i * 3 + c] = int((0.8 + h * 0.2) * 255.0)
				ribs[i * 3 + c] = int(rib * 255.0)
			normal[i * 3] = int(clampf(0.5 - dx * 0.18, 0.0, 1.0) * 255.0)
			normal[i * 3 + 1] = int(clampf(0.5 - dy * 0.18, 0.0, 1.0) * 255.0)
			normal[i * 3 + 2] = 255
	_tex["albedo"] = _to_texture(albedo, false)
	_tex["normal"] = _to_texture(normal, true)
	_tex["rough"] = _to_texture(rough, false)
	_tex["ribs"] = _to_texture(ribs, false)


static func concrete_material(tint: Color) -> StandardMaterial3D:
	var key: String = "concrete_" + tint.to_html()
	if _mats.has(key):
		return _mats[key]
	_ensure_textures()
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = _tex["albedo"]
	m.normal_enabled = true
	m.normal_texture = _tex["normal"]
	m.normal_scale = 0.6
	m.roughness = 0.95
	m.roughness_texture = _tex["rough"]
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.25, 0.25, 0.25)
	_mats[key] = m
	return m


static func canopy_material() -> StandardMaterial3D:
	if _mats.has("canopy"):
		return _mats["canopy"]
	_ensure_textures()
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = Color(0.8, 0.16, 0.12)
	m.albedo_texture = _tex["ribs"]
	m.roughness = 0.55
	m.metallic = 0.2
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	_mats["canopy"] = m
	return m


static func lamp_material() -> StandardMaterial3D:
	if _mats.has("lamp"):
		return _mats["lamp"]
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.82, 0.52)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.78, 0.45)
	m.emission_energy_multiplier = 1.4
	_mats["lamp"] = m
	return m


static func _ao_material() -> StandardMaterial3D:
	if _mats.has("ao"):
		return _mats["ao"]
	var img: Image = Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	var mid: float = float(TEX_SIZE) * 0.5
	for y: int in range(TEX_SIZE):
		for x: int in range(TEX_SIZE):
			var d: float = Vector2(float(x) - mid, float(y) - mid).length() / mid
			img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.55 * (1.0 - smoothstep(0.25, 1.0, d))))
	img.generate_mipmaps()
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_mats["ao"] = m
	return m


static func decorate(system: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	var old: Node = system.get_node_or_null(AO_NAME)
	if old != null:
		system.remove_child(old)
		old.queue_free()
	if not system.has_meta("v6_07_feet"):
		return
	var feet: PackedVector3Array = system.get_meta("v6_07_feet")
	if feet.is_empty():
		return
	var width: float = float(system.get_meta("v6_07_ao_size", 2.0))
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(width, width)
	plane.material = _ao_material()
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = plane
	mm.instance_count = feet.size()
	for i: int in range(feet.size()):
		var p: Vector3 = feet[i]
		p.y = ground_y(terrain, world_seed, p.x, p.z, p.y) + 0.07
		mm.set_instance_transform(i, Transform3D(Basis(), p))
	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.name = AO_NAME
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	system.add_child(mmi)


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null:
		return
	for system_name: String in SYSTEMS:
		var system: Node = world_root.find_child(system_name, true, false)
		if String(world_root.name) == system_name:
			system = world_root
		if system != null:
			decorate(system, terrain, world_seed)
