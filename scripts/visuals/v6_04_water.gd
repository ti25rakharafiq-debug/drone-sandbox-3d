extends RefCounted
# V6.0 Akun 04 - material air bersama (danau, sungai, laut, curug, kolam).

const Layout := preload("res://scripts/world/biome_layout.gd")
const TerrainRef := preload("res://scripts/world/terrain_chunk_builder.gd")
const TEX_SIZE: int = 256
const LAKE: int = 0
const RIVER: int = 1
const SEA: int = 2
const STREAM: int = 3
const POOL: int = 4

const WATER_SHADER: String = """
shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_schlick_ggx;
uniform sampler2D wave_tex : filter_linear_mipmap, repeat_enable;
uniform int kind = 0;
uniform vec2 river_origin = vec2(-816.0, 544.0);
uniform float coast_line = 1250.0;
uniform vec2 impact = vec2(-20.2, -17.0);
varying vec3 wpos;
varying vec2 lpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lpos = VERTEX.xz;
	if (kind == 2) {
		VERTEX.y += sin(wpos.x * 0.009 + TIME * 0.9) * 0.12 + sin(wpos.z * 0.02 - TIME * 1.1) * 0.10;
	}
}

void fragment() {
	vec2 flow_uv = wpos.xz;
	vec2 drift_a = vec2(0.55, 0.35);
	vec2 drift_b = vec2(-0.40, -0.25);
	if (kind == 1) {
		float bend = river_origin.x + 40.0 * sin((wpos.z - river_origin.y) / 110.0);
		flow_uv = vec2(wpos.x - bend, wpos.z);
		drift_a = vec2(0.0, -2.4);
		drift_b = vec2(0.15, -1.5);
	} else if (kind == 3) {
		flow_uv = vec2(UV.x * 12.0, UV.y * 9.0);
		drift_a = vec2(0.0, -2.0);
		drift_b = vec2(0.10, -1.2);
	}
	vec4 wa = texture(wave_tex, (flow_uv + drift_a * TIME) / 17.0);
	vec4 wb = texture(wave_tex, (flow_uv.yx + drift_b.yx * TIME) / 7.3 + vec2(0.37, 0.61));
	vec4 wide = texture(wave_tex, wpos.xz / 131.0 + vec2(TIME * 0.004, 0.0));
	float grain = wa.b * 0.55 + wb.b * 0.45;
	float broad = wide.a - 0.5;
	float shallow = 0.0;
	float wet = 0.0;
	float band = 0.0;
	float core = 0.0;
	if (kind == 0) {
		float e = UV.x + broad * 0.05;
		shallow = smoothstep(0.62, 0.98, e);
		wet = smoothstep(0.92, 1.0, e);
		band = smoothstep(0.95, 0.99, e) * (1.0 - smoothstep(1.02, 1.07, e));
	} else if (kind == 1) {
		float e = abs(flow_uv.x) + broad * 6.0;
		shallow = smoothstep(7.0, 22.0, e);
		wet = smoothstep(15.0, 23.0, e);
		band = smoothstep(18.0, 23.0, e) + smoothstep(0.62, 0.78, wa.b) * 0.35;
	} else if (kind == 2) {
		float dz = wpos.z - coast_line + broad * 14.0 + sin(TIME * 0.7 + wpos.x * 0.023) * 1.5;
		shallow = 1.0 - smoothstep(4.0, 110.0, dz);
		band = 1.0 - smoothstep(1.0, 8.0, abs(dz - 1.0));
	} else if (kind == 3) {
		float e = abs(UV.x - 0.5) * 2.0 + broad * 0.3;
		shallow = smoothstep(0.25, 0.95, e);
		wet = smoothstep(0.60, 1.0, e);
		band = smoothstep(0.72, 1.0, e) + smoothstep(0.62, 0.78, wa.b) * 0.35;
	} else {
		float r = length(lpos);
		float d = distance(lpos, impact);
		shallow = smoothstep(14.0, 37.0, r + broad * 8.0);
		wet = smoothstep(31.0, 38.0, r);
		float ripple = smoothstep(0.65, 1.0, sin(d * 1.3 - TIME * 4.0 + wide.a * 7.0));
		band = smoothstep(32.0, 36.5, r + broad * 6.0) + ripple * (1.0 - smoothstep(8.0, 22.0, d));
		core = 1.0 - smoothstep(3.0, 13.0, d + (grain - 0.5) * 12.0);
	}
	vec2 slope = (wa.rg - vec2(0.5)) + (wb.gr - vec2(0.5));
	vec3 nw = normalize(vec3(-slope.x * 0.55, 1.0, -slope.y * 0.55));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	vec3 water = mix(vec3(0.010, 0.095, 0.165), vec3(0.055, 0.340, 0.280), shallow);
	water *= (1.0 + broad * 0.35) * (1.0 - wet * 0.42);
	vec3 sky = mix(vec3(0.24, 0.45, 0.64), vec3(0.74, 0.62, 0.48), smoothstep(0.45, 0.95, fres));
	float foam = clamp(band, 0.0, 1.0) * smoothstep(0.44, 0.66, grain);
	foam = clamp(max(foam, core), 0.0, 1.0);
	float far_mix = smoothstep(60.0, 240.0, length(VERTEX));
	ALBEDO = mix(mix(water, sky, fres * 0.70), vec3(0.78, 0.86, 0.85), foam * 0.82);
	ROUGHNESS = mix(mix(0.12, 0.45, far_mix), 0.85, foam);
	SPECULAR = 0.4;
}
"""

const FALL_SHADER: String = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform sampler2D wave_tex : filter_linear_mipmap, repeat_enable;
uniform float speed = 1.6;
varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = TIME * speed;
	float s1 = texture(wave_tex, vec2(UV.x * 1.7, UV.y * 0.22 - t * 0.16)).b;
	float s2 = texture(wave_tex, vec2(UV.x * 3.9 + 0.41, UV.y * 0.45 - t * 0.50)).b;
	float churn = texture(wave_tex, vec2(UV.x * 1.3, UV.y * 1.2 - t * 0.70)).a;
	float side = abs(UV.x - 0.5) * 2.0;
	if (side + (s2 - 0.5) * 0.9 > 0.95) {
		discard;
	}
	float streak = smoothstep(0.42, 0.68, s1 * 0.55 + s2 * 0.45);
	float low_foam = 1.0 - smoothstep(13.0, 27.0, wpos.y);
	float lip_foam = smoothstep(85.0, 92.0, wpos.y);
	float ledge_foam = 1.0 - smoothstep(1.0, 6.0, abs(wpos.y - 50.0));
	float foam = max(low_foam, max(lip_foam, ledge_foam) * 0.75);
	foam = clamp(foam * smoothstep(0.25, 0.70, churn) * 1.5 + side * side * 0.25, 0.0, 1.0);
	vec3 col = mix(vec3(0.10, 0.36, 0.42), vec3(0.62, 0.80, 0.84), streak);
	ALBEDO = mix(col, vec3(0.90, 0.95, 0.96), foam);
}
"""

static var _tex: ImageTexture = null
static var _mats: Dictionary = {}


static func _noise_bytes(noise_seed: int, freq: float, octaves: int) -> PackedByteArray:
	var fn: FastNoiseLite = FastNoiseLite.new()
	fn.seed = noise_seed
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = freq
	fn.fractal_octaves = octaves
	var img: Image = fn.get_seamless_image(TEX_SIZE, TEX_SIZE)
	img.convert(Image.FORMAT_L8)
	return img.get_data()


# RG = kemiringan gelombang, B = noise halus (busa/streak), A = noise lebar.
static func wave_texture() -> ImageTexture:
	if _tex != null:
		return _tex
	var height_map: PackedByteArray = _noise_bytes(4041, 0.025, 4)
	var fine_map: PackedByteArray = _noise_bytes(4042, 0.060, 3)
	var wide_map: PackedByteArray = _noise_bytes(4043, 0.014, 3)
	var data: PackedByteArray = PackedByteArray()
	data.resize(TEX_SIZE * TEX_SIZE * 4)
	for y in range(TEX_SIZE):
		var row: int = y * TEX_SIZE
		var up: int = ((y + TEX_SIZE - 1) % TEX_SIZE) * TEX_SIZE
		var down: int = ((y + 1) % TEX_SIZE) * TEX_SIZE
		for x in range(TEX_SIZE):
			var dx: int = height_map[row + (x + 1) % TEX_SIZE] - height_map[row + (x + TEX_SIZE - 1) % TEX_SIZE]
			var dy: int = height_map[down + x] - height_map[up + x]
			var i: int = (row + x) * 4
			data[i] = clampi(128 + dx * 3, 0, 255)
			data[i + 1] = clampi(128 + dy * 3, 0, 255)
			data[i + 2] = fine_map[row + x]
			data[i + 3] = wide_map[row + x]
	var out: Image = Image.create_from_data(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8, data)
	out.generate_mipmaps()
	_tex = ImageTexture.create_from_image(out)
	return _tex


static func _make(code: String) -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = code
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("wave_tex", wave_texture())
	return mat


static func water_material(water_kind: int) -> ShaderMaterial:
	var key: String = "water_%d" % water_kind
	if not _mats.has(key):
		var mat: ShaderMaterial = _make(WATER_SHADER)
		mat.set_shader_parameter("kind", water_kind)
		mat.set_shader_parameter("river_origin", Layout.LAKE_CENTER)
		mat.set_shader_parameter("coast_line", TerrainRef.COAST_Z)
		_mats[key] = mat
	return _mats[key]


static func pool_material(impact_at: Vector2) -> ShaderMaterial:
	var mat: ShaderMaterial = water_material(POOL)
	mat.set_shader_parameter("impact", impact_at)
	return mat


static func fall_material(flow_speed: float) -> ShaderMaterial:
	var key: String = "fall_%.2f" % flow_speed
	if not _mats.has(key):
		var mat: ShaderMaterial = _make(FALL_SHADER)
		mat.set_shader_parameter("speed", flow_speed)
		_mats[key] = mat
	return _mats[key]


static func _material_for(node_label: String) -> ShaderMaterial:
	if node_label == "Water":
		return water_material(LAKE)
	if node_label == "River":
		return water_material(RIVER)
	if node_label.begins_with("Sea_"):
		return water_material(SEA)
	if node_label.begins_with("Stream"):
		return water_material(STREAM)
	if node_label == "PlungePool":
		return water_material(POOL)
	if node_label.begins_with("Curug"):
		return fall_material(1.6)
	return null


# Idempotent: node yang sudah bertanda v6_04_done dilewati.
static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null:
		return
	var stack: Array[Node] = [world_root]
	while not stack.is_empty():
		var item: Node = stack.pop_back()
		stack.append_array(item.get_children())
		var mi: MeshInstance3D = item as MeshInstance3D
		if mi == null or mi.has_meta("v6_04_done"):
			continue
		if not (mi.material_override is ShaderMaterial):
			continue
		var mat: ShaderMaterial = _material_for(String(mi.name))
		if mat != null:
			mi.material_override = mat
			mi.set_meta("v6_04_done", true)
