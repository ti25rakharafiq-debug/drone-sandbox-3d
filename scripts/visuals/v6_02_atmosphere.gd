extends RefCounted
## V6.0 Akun 02: langit, cahaya, fog jauh, color grade. Renderer: gl_compatibility.
## quality: 0=KENTANG, 1=SEIMBANG, 2=TINGGI. Aman dipanggil berulang.

const KEEPER_NAME: String = "V6_02_CameraFar"
const ENV_NAME: String = "V6_02_Environment"
const HORIZON: Color = Color(0.74, 0.76, 0.78)
const FOG_BEGIN_M: Array[float] = [220.0, 260.0, 300.0]
const FOG_END_M: Array[float] = [720.0, 850.0, 950.0]
const CAM_FAR_M: Array[float] = [900.0, 1000.0, 1200.0]

static var _sky: Sky = null


class FarKeeper extends Node:
    var far_m: float = 1000.0
    var wait_s: float = 0.0

    func _process(delta: float) -> void:
        wait_s -= delta
        if wait_s > 0.0:
            return
        wait_s = 0.5
        var cam: Camera3D = get_viewport().get_camera_3d()
        if cam != null and not is_equal_approx(cam.far, far_m):
            cam.far = far_m


static func apply(world_root: Node, env: WorldEnvironment = null, sun: DirectionalLight3D = null, quality: int = 1) -> void:
    if world_root == null or not world_root.is_inside_tree():
        push_warning("[V6_02] world_root belum ada di tree, dilewati")
        return
    var level: int = clampi(quality, 0, 2)
    var holder: WorldEnvironment = env
    if holder == null:
        holder = _find_first(world_root, "WorldEnvironment") as WorldEnvironment
    if holder == null:
        holder = WorldEnvironment.new()
        holder.name = ENV_NAME
        world_root.add_child(holder)
    if holder.environment == null:
        holder.environment = Environment.new()
    _setup_look(holder.environment, level)

    var key_light: DirectionalLight3D = sun
    if key_light == null:
        key_light = _find_first(world_root, "DirectionalLight3D") as DirectionalLight3D
    if key_light != null:
        _setup_sun(key_light, level)
    _setup_far(world_root, CAM_FAR_M[level])


static func _find_first(world_root: Node, type_name: String) -> Node:
    var found: Array[Node] = world_root.find_children("*", type_name, true, false)
    if found.is_empty():
        found = world_root.get_tree().root.find_children("*", type_name, true, false)
    for item: Node in found:
        if not item.is_queued_for_deletion():
            return item
    return null


static func _get_sky() -> Sky:
    if _sky != null:
        return _sky
    var mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
    mat.sky_top_color = Color(0.20, 0.43, 0.82)
    mat.sky_horizon_color = HORIZON
    mat.sky_curve = 0.12
    mat.ground_horizon_color = HORIZON
    mat.ground_bottom_color = Color(0.30, 0.27, 0.22)
    mat.ground_curve = 0.08
    mat.sun_angle_max = 12.0
    mat.sun_curve = 0.12
    _sky = Sky.new()
    _sky.sky_material = mat
    _sky.radiance_size = Sky.RADIANCE_SIZE_64
    return _sky


static func _setup_look(look: Environment, level: int) -> void:
    look.background_mode = Environment.BG_SKY
    look.sky = _get_sky()
    look.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    look.ambient_light_color = Color(0.60, 0.68, 0.80)
    look.ambient_light_energy = 0.55

    look.fog_enabled = true
    look.fog_mode = Environment.FOG_MODE_DEPTH
    look.fog_light_color = HORIZON
    look.fog_light_energy = 1.0
    look.fog_sun_scatter = 0.0
    look.fog_density = 0.85
    look.fog_depth_begin = FOG_BEGIN_M[level]
    look.fog_depth_end = FOG_END_M[level]
    look.fog_depth_curve = 1.4
    look.fog_sky_affect = 0.0
    look.fog_height_density = 0.0

    look.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    look.tonemap_exposure = 1.0
    look.tonemap_white = 1.0
    look.adjustment_enabled = true
    look.adjustment_brightness = 1.0
    look.adjustment_contrast = 1.10
    look.adjustment_saturation = 1.15

    look.glow_enabled = level > 0
    look.glow_intensity = 0.6
    look.glow_bloom = 0.0
    look.glow_hdr_threshold = 1.05

    look.ssao_enabled = false
    look.ssr_enabled = false
    look.ssil_enabled = false
    look.sdfgi_enabled = false
    look.volumetric_fog_enabled = false


static func _setup_sun(key_light: DirectionalLight3D, level: int) -> void:
    key_light.rotation_degrees = Vector3(-36.0, 35.0, 0.0)
    key_light.light_color = Color(1.0, 0.90, 0.73)
    key_light.light_energy = 1.15
    key_light.shadow_enabled = level > 0
    if level == 0:
        return
    if level == 1:
        key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
        key_light.directional_shadow_max_distance = 130.0
    else:
        key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
        key_light.directional_shadow_max_distance = 180.0
        key_light.directional_shadow_split_1 = 0.25
        key_light.directional_shadow_blend_splits = false
    key_light.directional_shadow_fade_start = 0.85
    key_light.shadow_bias = 0.08
    key_light.shadow_normal_bias = 1.5


static func _setup_far(world_root: Node, far_m: float) -> void:
    var old: Node = world_root.get_node_or_null(KEEPER_NAME)
    if old != null:
        world_root.remove_child(old)
        old.queue_free()
    var keeper: FarKeeper = FarKeeper.new()
    keeper.name = KEEPER_NAME
    keeper.far_m = far_m
    world_root.add_child(keeper)
