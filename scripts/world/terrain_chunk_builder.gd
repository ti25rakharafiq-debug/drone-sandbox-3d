class_name TerrainChunkBuilder
extends RefCounted
# Terrain 3600x3600. sample_height() identik dengan permukaan mesh dan collision.
# Ring dalam memakai sel 10 m, ring luar 20 m dengan sambungan tanpa celah.
# v3.0: kota 1.5x, gunung curug + kolam + sungai hulu, laut pesisir selatan.

const Layout := preload("res://scripts/world/biome_layout.gd")

const WORLD_HALF: float = 1800.0
const CELL: float = 10.0
const GRID: int = 360
const CHUNKS: int = 10
const CHUNK_SIZE: float = 360.0
const FINE_CELLS: int = 36
const COARSE_CELLS: int = 18
const FINE_RADIUS: float = 1000.0
const NORMAL_STEP: float = 10.0
const CITY_HEIGHT: float = 2.0
const MILITARY_HEIGHT: float = 4.0
const LAKE_CENTER: Vector2 = Layout.LAKE_CENTER
const LAKE_RADIUS: float = Layout.LAKE_RADIUS
const DESERT_RECT: Rect2 = Layout.DESERT_RECT
const DESERT_CAMP: Vector2 = Layout.DESERT_CAMP
const SAND_TEX_SIZE: int = 256
# Lebar rata = setengah lebar jalan + ROAD_FLAT (cukup untuk satu diagonal sel 10 m).
const ROAD_FLAT: float = 14.0
const ROAD_BLEND: float = 16.0
const ROAD_DEFAULT_WIDTH: float = 16.0
const ROAD_MAX_WIDTH: float = 32.0
const FLOOR_THICKNESS: float = 8.0
const ROAD_SAMPLE: float = 40.0
# Jarak diukur ke pusat AABB chunk: 340 m pandang + 255 m setengah diagonal.
const VISIBLE_END: float = 600.0
const COLLIDER_TOL: float = 0.2

# Kontrak Bersama v3.0. Ditulis langsung karena BiomeLayout lama masih memakai radius 1x.
const CITY_FLAT_RECT: Rect2 = Rect2(-335.0, -335.0, 670.0, 670.0)
const CITY_MID_RADIUS_V3: float = 520.0
const SEA_LEVEL: float = 0.0
const COAST_Z: float = 1250.0
const BEACH_START_Z: float = 1205.0
const COAST_BLEND_Z: float = 1060.0
const MOUNTAIN_CENTER: Vector2 = Vector2(-1280.0, -1200.0)
const MOUNTAIN_RADIUS: float = 360.0
const MOUNTAIN_PEAK_Y: float = 138.0
const MOUNTAIN_FOOT_Y: float = 12.0
const WATERFALL_TOP: Vector3 = Vector3(-1135.0, 92.0, -1045.0)
const POOL_CENTER: Vector2 = Vector2(-1065.0, -975.0)
const POOL_RADIUS: float = 38.0
const POOL_Y: float = 12.0
const POOL_FLOOR_Y: float = 8.5
const CANDI_GUARD_CENTER: Vector2 = Layout.CANDI_CENTER
const CANDI_GUARD_RADIUS: float = 85.0
const WATERFALL_STREAM_POINTS: Array[Vector2] = [
	Vector2(-1065.0, -975.0), Vector2(-1140.0, -760.0), Vector2(-1170.0, -480.0),
	Vector2(-1120.0, -180.0), Vector2(-1030.0, 80.0), Vector2(-940.0, 290.0),
	Vector2(-880.0, 400.0),
]
const STREAM_START_Y: float = 11.5
const STREAM_END_Y: float = -1.5
const STREAM_HALF: float = 7.0
const STREAM_BANK: float = 20.0
const STREAM_REACH: float = 100.0
const STREAM_BOUNDS: Rect2 = Rect2(-1290.0, -1095.0, 530.0, 1615.0)
# Chunk di area ini wajib sel 10 m: parit 14 m tidak terbentuk pada sel 20 m.
const ESTUARY_AREA: Rect2 = Rect2(-758.0, 1090.0, 130.0, 220.0)

const PALETTE: Dictionary = {
	"city": Color(0.37, 0.39, 0.32),
	"suburb": Color(0.33, 0.52, 0.22),
	"rural": Color(0.29, 0.57, 0.19),
	"forest": Color(0.13, 0.27, 0.11),
	"savanna": Color(0.56, 0.51, 0.23),
	"desert": Color(0.68, 0.51, 0.31),
	"wetland": Color(0.29, 0.29, 0.17),
	"lake": Color(0.55, 0.48, 0.32),
	"military": Color(0.47, 0.45, 0.39),
}

# COLOR.a = bobot pasir. sand_detail: riak/butiran; ground_detail: RG normal batu, B rumput, A strata.
const TERRAIN_SHADER: String = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

uniform sampler2D sand_detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D ground_detail : filter_linear_mipmap, repeat_enable;

varying vec3 world_pos;
varying float slope_up;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	slope_up = NORMAL.y;
	if (!OUTPUT_IS_SRGB) {
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
}

void fragment() {
	float sand = COLOR.a;
	vec2 p = world_pos.xz;
	vec4 fine = texture(sand_detail, p / 6.0);
	vec4 broad = texture(sand_detail, p.yx / 47.0);
	vec4 ground = texture(ground_detail, p / 9.0);
	vec4 macro = texture(ground_detail, vec2(p.x * 0.8 - p.y * 0.6, p.x * 0.6 + p.y * 0.8) / 173.0);
	vec4 cliff = texture(ground_detail, vec2((p.x + p.y) / 18.0, world_pos.y / 12.0));
	float grass = clamp((COLOR.g - max(COLOR.r, COLOR.b)) * 9.0, 0.0, 1.0) * (1.0 - sand);
	float rock = (1.0 - smoothstep(0.68, 0.86, slope_up)) * (1.0 - sand * 0.7);
	float wet = (1.0 - smoothstep(0.15, 0.85, world_pos.y)) * smoothstep(-1.2, -0.1, world_pos.y);
	float soil = (0.82 + fine.a * 0.36) * (0.90 + broad.a * 0.20);
	float blade = 0.70 + ground.b * 0.60;
	float dune = (0.80 + fine.b * 0.40) * (0.92 + broad.b * 0.16);
	vec3 tone = COLOR.rgb * mix(mix(soil, soil * blade, grass), dune, sand);
	vec3 tint_mix = mix(vec3(1.14, 1.04, 0.82), vec3(0.86, 0.98, 0.90), macro.b);
	tone *= mix(vec3(1.0), tint_mix * (0.86 + macro.a * 0.28), grass);
	vec3 stone = mix(COLOR.rgb, vec3(0.16, 0.13, 0.10), 0.55) * (0.55 + cliff.a * 0.90);
	tone = mix(tone, stone, rock);
	ALBEDO = tone * mix(1.0, 0.62, wet);
	ROUGHNESS = mix(0.96, 0.24, wet);
	SPECULAR = mix(0.04, 0.45, wet);
	vec2 grain = (fine.rg * 2.0 - 1.0) * mix(0.12, 0.45, sand);
	vec2 crag = (ground.rg * 2.0 - 1.0) * 0.6;
	vec2 slope = mix(grain, crag, rock);
	float near_fade = 1.0 - smoothstep(60.0, 220.0, length(VERTEX));
	vec3 bump = (VIEW_MATRIX * vec4(slope.x, 0.0, slope.y, 0.0)).xyz;
	NORMAL = normalize(NORMAL + bump * near_fade);
}
"""

static var _sand_tex: ImageTexture
static var _ground_tex: ImageTexture
static var _terr_cache_ready: bool = false
static var _terr_cache_seed: int = 0
static var _terr_cache_shore: float = 0.0
static var _terr_cache_cells: PackedInt32Array = PackedInt32Array()
static var _terr_cache_chunks: Array[PackedFloat32Array] = []

var load_tick: Callable

var _seed: int = 0
var _ready: bool = false
var _chunks: Array[PackedFloat32Array] = []
var _base_noise: FastNoiseLite
var _hill_noise: FastNoiseLite
var _peak_noise: FastNoiseLite
var _layout_script: Script
var _has_road_info: bool = false
var _oasis: Vector2 = Vector2.INF
var _candi: Vector2 = Vector2.INF
var _mil_gate: Vector2 = Vector2.INF
var _beach: Vector2 = Vector2.INF
var _seg_a: PackedVector2Array = PackedVector2Array()
var _seg_b: PackedVector2Array = PackedVector2Array()
var _seg_ha: PackedFloat32Array = PackedFloat32Array()
var _seg_hb: PackedFloat32Array = PackedFloat32Array()
var _seg_w: PackedFloat32Array = PackedFloat32Array()
var _cell_counts: PackedInt32Array = PackedInt32Array()
var _stream_shore: float = 1300.0


static func river_x(z: float) -> float:
	return LAKE_CENTER.x + 40.0 * sin((z - LAKE_CENTER.y) / 110.0)


static func river_distance(x: float, z: float) -> float:
	if z < LAKE_CENTER.y + LAKE_RADIUS * 0.65:
		return 1.0e9
	return absf(x - river_x(z))


# RG = kemiringan riak, B = butiran pasir, A = butiran tanah/rumput. Dibuat sekali.
static func _sand_texture() -> ImageTexture:
	if _sand_tex != null:
		return _sand_tex
	var size: int = SAND_TEX_SIZE
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 90210
	var height: PackedFloat32Array = PackedFloat32Array()
	var tone: PackedFloat32Array = PackedFloat32Array()
	var lattice: PackedFloat32Array = PackedFloat32Array()
	height.resize(size * size)
	tone.resize(size * size)
	lattice.resize(64 * 64)
	for i in range(64 * 64):
		lattice[i] = rng.randf()
	for y in range(size):
		var v: float = float(y) / float(size)
		for x in range(size):
			var u: float = float(x) / float(size)
			var warp: float = sin(TAU * (2.0 * u + v)) * 0.9 + sin(TAU * (3.0 * v - u)) * 0.5
			var ripple: float = sin(TAU * (3.0 * u + 8.0 * v) + warp)
			var grain: float = rng.randf() - 0.5
			height[y * size + x] = ripple * 0.9 + grain * 0.35
			tone[y * size + x] = clampf(0.5 + ripple * 0.12 + grain * 0.6, 0.0, 1.0)
	var data: PackedByteArray = PackedByteArray()
	data.resize(size * size * 4)
	for y in range(size):
		for x in range(size):
			var dx: float = height[y * size + (x + 1) % size] - height[y * size + (x + size - 1) % size]
			var dy: float = height[((y + 1) % size) * size + x] - height[((y + size - 1) % size) * size + x]
			var gx: float = float(x) / 4.0
			var gy: float = float(y) / 4.0
			var x0: int = int(gx)
			var y0: int = int(gy)
			var x1: int = (x0 + 1) % 64
			var y1: int = (y0 + 1) % 64
			var top: float = lerpf(lattice[y0 * 64 + x0], lattice[y0 * 64 + x1], gx - float(x0))
			var bottom: float = lerpf(lattice[y1 * 64 + x0], lattice[y1 * 64 + x1], gx - float(x0))
			var clump: float = clampf(lerpf(top, bottom, gy - float(y0)) * 0.7 + rng.randf() * 0.3, 0.0, 1.0)
			var i: int = (y * size + x) * 4
			data[i] = int(clampf(0.5 - dx * 0.6, 0.0, 1.0) * 255.0)
			data[i + 1] = int(clampf(0.5 - dy * 0.6, 0.0, 1.0) * 255.0)
			data[i + 2] = int(tone[y * size + x] * 255.0)
			data[i + 3] = int(clump * 255.0)
	var img: Image = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	_sand_tex = ImageTexture.create_from_image(img)
	return _sand_tex


static func _noise_bytes(noise_seed: int, freq: float, kind: FastNoiseLite.NoiseType) -> PackedByteArray:
	var gen: FastNoiseLite = FastNoiseLite.new()
	gen.seed = noise_seed
	gen.noise_type = kind
	gen.frequency = freq
	gen.fractal_octaves = 3
	var img: Image = gen.get_seamless_image(256, 256)
	img.convert(Image.FORMAT_L8)
	return img.get_data()


# Tekstur 256 px bermipmap, dibuat sekali.
static func ground_texture() -> ImageTexture:
	if _ground_tex != null:
		return _ground_tex
	var grass: PackedByteArray = _noise_bytes(731, 0.11, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	var crag: PackedByteArray = _noise_bytes(977, 0.035, FastNoiseLite.TYPE_CELLULAR)
	var data: PackedByteArray = PackedByteArray()
	data.resize(256 * 256 * 4)
	for y in range(256):
		for x in range(256):
			var k: int = y * 256 + x
			var dx: float = float(crag[y * 256 + (x + 1) % 256] - crag[y * 256 + (x + 255) % 256]) / 255.0
			var dy: float = float(crag[((y + 1) % 256) * 256 + x] - crag[((y + 255) % 256) * 256 + x]) / 255.0
			var rough: float = float(crag[k]) / 255.0
			var strata: float = 0.5 + 0.5 * sin(TAU * 6.0 * float(y) / 256.0 + rough * 4.0)
			data[k * 4] = int(clampf(0.5 - dx * 2.0, 0.0, 1.0) * 255.0)
			data[k * 4 + 1] = int(clampf(0.5 - dy * 2.0, 0.0, 1.0) * 255.0)
			data[k * 4 + 2] = grass[k]
			data[k * 4 + 3] = int(clampf(strata * 0.45 + rough * 0.55, 0.0, 1.0) * 255.0)
	var out: Image = Image.create_from_data(256, 256, false, Image.FORMAT_RGBA8, data)
	out.generate_mipmaps()
	_ground_tex = ImageTexture.create_from_image(out)
	return _ground_tex


func sample_height(x: float, z: float, world_seed: int) -> float:
	_ensure(world_seed)
	if not (is_finite(x) and is_finite(z)):
		return CITY_HEIGHT
	return _lookup(x, z)


func sample_normal(x: float, z: float, world_seed: int) -> Vector3:
	var e: float = 2.0
	var hl: float = sample_height(x - e, z, world_seed)
	var hr: float = sample_height(x + e, z, world_seed)
	var hu: float = sample_height(x, z - e, world_seed)
	var hd: float = sample_height(x, z + e, world_seed)
	return Vector3(hl - hr, 2.0 * e, hu - hd).normalized()


func get_zone_at(x: float, z: float) -> String:
	var p: Vector2 = Vector2(x, z)
	# Laut selatan dilaporkan "lake" agar modul lama tetap mengenalinya sebagai air.
	if z >= COAST_Z:
		return "lake"
	if p.distance_to(LAKE_CENTER) <= LAKE_RADIUS or river_distance(x, z) <= 26.0:
		return "lake"
	if Layout.MILITARY_RECT.has_point(p):
		return "military"
	if DESERT_RECT.has_point(p):
		return "desert"
	if (absf(x) <= 260.0 and absf(z) <= 260.0) or float(Layout.get_city_density(x, z)) > 0.5:
		return "city"
	var w: Dictionary = Layout.get_weights(x, z)
	if float(w.get("forest", 0.0)) > 0.45:
		return "forest"
	return "plains"


func build(world_seed: int) -> Node3D:
	_ensure(world_seed)
	var root: Node3D = Node3D.new()
	root.name = "Terrain"
	var shader: Shader = Shader.new()
	shader.code = TERRAIN_SHADER
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("sand_detail", _sand_texture())
	mat.set_shader_parameter("ground_detail", ground_texture())
	for cz in range(CHUNKS):
		for cx in range(CHUNKS):
			root.add_child(_build_chunk(cx, cz, mat))
			_terr_tick()
	return root


func _ensure(world_seed: int) -> void:
	if _ready and (world_seed == _seed or world_seed == 0):
		return
	if _ready:
		print("[Terrain] _ensure rebuild! old_seed=%d new_seed=%d" % [_seed, world_seed])
	_seed = world_seed
	_base_noise = _make_noise(world_seed, 0.0042, 3)
	_hill_noise = _make_noise(world_seed + 11, 0.0030, 4)
	_peak_noise = _make_noise(world_seed + 29, 0.0016, 3)
	_peak_noise.fractal_gain = 0.4
	_read_layout()
	if _terr_cache_ready and _terr_cache_seed == world_seed:
		_stream_shore = _terr_cache_shore
		_cell_counts = _terr_cache_cells.duplicate()
		_chunks = _terr_cache_chunks.duplicate()
		_ready = true
		return
	_stream_shore = _find_stream_shore()
	_build_cell_counts()
	_build_roads()
	_chunks.clear()
	for cz in range(CHUNKS):
		for cx in range(CHUNKS):
			_chunks.append(_chunk_heights(cx, cz))
			_terr_tick()
	for cz in range(CHUNKS):
		for cx in range(CHUNKS):
			_stitch(cx, cz)
	_seg_a.clear()
	_seg_b.clear()
	_seg_ha.clear()
	_seg_hb.clear()
	_seg_w.clear()
	_ready = true
	_terr_cache_seed = world_seed
	_terr_cache_shore = _stream_shore
	_terr_cache_cells = _cell_counts.duplicate()
	_terr_cache_chunks = _chunks.duplicate()
	_terr_cache_ready = true


func _terr_tick() -> void:
	if load_tick.is_valid():
		load_tick.call()


func _make_noise(s: int, freq: float, octaves: int) -> FastNoiseLite:
	var n: FastNoiseLite = FastNoiseLite.new()
	n.seed = s
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_octaves = octaves
	return n


# API dan landmark baru BiomeLayout dibaca defensif agar tetap bisa di-parse tanpa mereka.
func _read_layout() -> void:
	_layout_script = Layout
	_has_road_info = false
	for info: Dictionary in _layout_script.get_script_method_list():
		if info["name"] == "get_road_info":
			_has_road_info = true
	var constants: Dictionary = _layout_script.get_script_constant_map()
	_oasis = constants.get("OASIS_CENTER", Vector2.INF)
	_candi = constants.get("CANDI_CENTER", Vector2.INF)
	_mil_gate = constants.get("MILITARY_GATE", Vector2.INF)
	_beach = constants.get("LAKE_BEACH", Vector2.INF)


func _road_info(x: float, z: float) -> Dictionary:
	if _has_road_info:
		return _layout_script.call("get_road_info", x, z)
	return {
		"factor": float(Layout.get_road_factor(x, z)),
		"width": ROAD_DEFAULT_WIDTH,
		"is_highway": true,
		"is_dirt": false,
		"dir": Vector2.ZERO,
	}


func _chunk_center(cx: int, cz: int) -> Vector2:
	return Vector2(-WORLD_HALF + (cx + 0.5) * CHUNK_SIZE, -WORLD_HALF + (cz + 0.5) * CHUNK_SIZE)


func _cells_for(cx: int, cz: int) -> int:
	return _cell_counts[cz * CHUNKS + cx]


func _build_cell_counts() -> void:
	_cell_counts.resize(CHUNKS * CHUNKS)
	for cz in range(CHUNKS):
		for cx in range(CHUNKS):
			var c: Vector2 = _chunk_center(cx, cz)
			var fine: bool = maxf(absf(c.x), absf(c.y)) < FINE_RADIUS or _needs_detail(cx, cz)
			_cell_counts[cz * CHUNKS + cx] = FINE_CELLS if fine else COARSE_CELLS


# Gunung curug, koridor sungai hulu, dan muara sungai.
func _needs_detail(cx: int, cz: int) -> bool:
	var area: Rect2 = Rect2(-WORLD_HALF + cx * CHUNK_SIZE, -WORLD_HALF + cz * CHUNK_SIZE, CHUNK_SIZE, CHUNK_SIZE)
	var nearest: Vector2 = MOUNTAIN_CENTER.clamp(area.position, area.end)
	if nearest.distance_to(MOUNTAIN_CENTER) < MOUNTAIN_RADIUS:
		return true
	if area.intersects(ESTUARY_AREA):
		return true
	for i in range(WATERFALL_STREAM_POINTS.size() - 1):
		var box: Rect2 = Rect2(WATERFALL_STREAM_POINTS[i], Vector2.ZERO).expand(WATERFALL_STREAM_POINTS[i + 1]).grow(STREAM_BANK + 4.0)
		if area.intersects(box):
			return true
	return false


func _chunk_heights(cx: int, cz: int) -> PackedFloat32Array:
	var cells: int = _cells_for(cx, cz)
	var step: float = CHUNK_SIZE / float(cells)
	var x0: float = -WORLD_HALF + cx * CHUNK_SIZE
	var z0: float = -WORLD_HALF + cz * CHUNK_SIZE
	var near: PackedInt32Array = _segments_near(Rect2(x0, z0, CHUNK_SIZE, CHUNK_SIZE).grow(ROAD_MAX_WIDTH * 0.5 + ROAD_FLAT + ROAD_BLEND))
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize((cells + 1) * (cells + 1))
	for j in range(cells + 1):
		for i in range(cells + 1):
			out[j * (cells + 1) + i] = _raw_height(x0 + i * step, z0 + j * step, near)
	return out


# Tepi chunk halus yang bersebelahan dengan chunk kasar dibuat lurus agar tidak retak.
func _stitch(cx: int, cz: int) -> void:
	if _cells_for(cx, cz) != FINE_CELLS:
		return
	var h: PackedFloat32Array = _chunks[cz * CHUNKS + cx]
	var n: int = FINE_CELLS + 1
	var sides: Array = [
		[Vector2i(0, -1), 0, 1],
		[Vector2i(0, 1), FINE_CELLS * n, 1],
		[Vector2i(-1, 0), 0, n],
		[Vector2i(1, 0), FINE_CELLS, n],
	]
	for side: Array in sides:
		var offset: Vector2i = side[0]
		var nx: int = cx + offset.x
		var nz: int = cz + offset.y
		if nx < 0 or nz < 0 or nx >= CHUNKS or nz >= CHUNKS:
			continue
		if _cells_for(nx, nz) != COARSE_CELLS:
			continue
		var start: int = side[1]
		var stride: int = side[2]
		for i in range(1, FINE_CELLS, 2):
			var k: int = start + i * stride
			h[k] = (h[k - stride] + h[k + stride]) * 0.5
	_chunks[cz * CHUNKS + cx] = h


func _lookup(x: float, z: float) -> float:
	var px: float = clampf(x + WORLD_HALF, 0.0, WORLD_HALF * 2.0 - 0.001)
	var pz: float = clampf(z + WORLD_HALF, 0.0, WORLD_HALF * 2.0 - 0.001)
	var cx: int = int(px / CHUNK_SIZE)
	var cz: int = int(pz / CHUNK_SIZE)
	var cells: int = _cells_for(cx, cz)
	var step: float = CHUNK_SIZE / float(cells)
	var gx: float = (px - cx * CHUNK_SIZE) / step
	var gz: float = (pz - cz * CHUNK_SIZE) / step
	var ix: int = mini(int(gx), cells - 1)
	var iz: int = mini(int(gz), cells - 1)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var index: int = cz * CHUNKS + cx
	var a: int = iz * (cells + 1) + ix
	var c: int = a + cells + 1
	if fx + fz <= 1.0:
		var h00: float = _chunks[index][a]
		return h00 + (_chunks[index][a + 1] - h00) * fx + (_chunks[index][c] - h00) * fz
	var h11: float = _chunks[index][c + 1]
	return h11 + (_chunks[index][c] - h11) * (1.0 - fx) + (_chunks[index][a + 1] - h11) * (1.0 - fz)


func _rect_distance(x: float, z: float, r: Rect2) -> float:
	var dx: float = maxf(maxf(r.position.x - x, x - r.end.x), 0.0)
	var dz: float = maxf(maxf(r.position.y - z, z - r.end.y), 0.0)
	return Vector2(dx, dz).length()


func _city_distance(x: float, z: float) -> float:
	var box: float = _rect_distance(x, z, CITY_FLAT_RECT)
	var ring: float = maxf(Vector2(x, z).distance_to(Layout.CITY_CENTER) - CITY_MID_RADIUS_V3, 0.0)
	return minf(box, ring)


func _dune_height(x: float, z: float) -> float:
	var warp: float = _base_noise.get_noise_2d(x, z) * 34.0
	var wave: float = 1.0 - absf(sin((x * 0.8 + z * 0.5 + warp) / 34.0))
	var swell: float = _hill_noise.get_noise_2d(x * 1.5, z * 1.5) * 0.5 + 0.5
	var h: float = 4.0 + wave * wave * 9.0 + swell * 8.0
	# Lapangan rata untuk tenda dan target latihan
	var camp_d: float = Vector2(x, z).distance_to(DESERT_CAMP)
	return lerpf(7.0, h, smoothstep(70.0, 130.0, camp_d))


# Tinggi dasar sebelum jalan, danau, dan sungai.
func _base_height(x: float, z: float) -> float:
	var h: float = maxf(3.0 + _base_noise.get_noise_2d(x, z) * 3.0, 0.8)

	var hill_mask: float = maxf(smoothstep(460.0, 720.0, -z), smoothstep(480.0, 760.0, -x))
	if hill_mask > 0.0:
		var hill: float = 5.0 + (_hill_noise.get_noise_2d(x, z) * 0.5 + 0.5) * 40.0
		h = lerpf(h, hill, hill_mask)

	# Punggungan membulat (tanpa lipatan tajam) dengan puncak dibatasi lunak.
	var mountain_mask: float = smoothstep(700.0, 1500.0, -z)
	if mountain_mask > 0.0:
		var n: float = _peak_noise.get_noise_2d(x, z)
		var broad: float = clampf(n * 0.5 + 0.5, 0.0, 1.0)
		var ridge: float = 1.0 - sqrt(n * n + 0.04)
		h += (broad * 62.0 + ridge * ridge * 48.0) * mountain_mask
		if h > 100.0:
			h = 100.0 + 32.0 * (1.0 - exp(-(h - 100.0) / 32.0))

	var desert_d: float = _rect_distance(x, z, DESERT_RECT)
	if desert_d < 220.0:
		h = lerpf(_dune_height(x, z), h, smoothstep(0.0, 220.0, desert_d))

	h = lerpf(CITY_HEIGHT, h, smoothstep(0.0, 140.0, _city_distance(x, z)))
	var mil_d: float = _rect_distance(x, z, Layout.MILITARY_RECT.grow(8.0))
	return lerpf(MILITARY_HEIGHT, h, smoothstep(0.0, 110.0, mil_d))


# x = jarak ke polyline sungai curug, y = panjang alur dari kolam sampai titik terdekat.
func _stream_info(p: Vector2) -> Vector2:
	var best: float = 1.0e9
	var best_arc: float = 0.0
	var arc: float = 0.0
	for i in range(WATERFALL_STREAM_POINTS.size() - 1):
		var a: Vector2 = WATERFALL_STREAM_POINTS[i]
		var ab: Vector2 = WATERFALL_STREAM_POINTS[i + 1] - a
		var length: float = ab.length()
		var t: float = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
		var d: float = p.distance_to(a + ab * t)
		if d < best:
			best = d
			best_arc = arc + length * t
		arc += length
	return Vector2(best, best_arc)


# Panjang alur sampai tepi danau; di titik inilah dasar sungai mencapai STREAM_END_Y.
func _find_stream_shore() -> float:
	var arc: float = 0.0
	for i in range(WATERFALL_STREAM_POINTS.size() - 1):
		var a: Vector2 = WATERFALL_STREAM_POINTS[i]
		var b: Vector2 = WATERFALL_STREAM_POINTS[i + 1]
		var length: float = a.distance_to(b)
		var steps: int = maxi(1, ceili(length / 2.0))
		for k in range(steps + 1):
			var t: float = float(k) / float(steps)
			if a.lerp(b, t).distance_to(LAKE_CENTER) <= LAKE_RADIUS:
				return arc + length * t
		arc += length
	return arc


# Kubah gunung, dinding curug di sisi tenggara, lalu pelataran kolam.
func _mountain_height(x: float, z: float, h: float) -> float:
	var p: Vector2 = Vector2(x, z)
	var r: float = p.distance_to(MOUNTAIN_CENTER)
	if r >= 560.0:
		return h
	# Punggungan lama di sekitar direndahkan agar hanya ada satu gunung yang menonjol.
	var out: float = lerpf(minf(h, 30.0), h, smoothstep(340.0, 560.0, r))
	var t: float = clampf(1.0 - r / MOUNTAIN_RADIUS, 0.0, 1.0)
	var dome: float = MOUNTAIN_FOOT_Y + (MOUNTAIN_PEAK_Y - MOUNTAIN_FOOT_Y) * t * (2.0 - t)
	dome += _base_noise.get_noise_2d(x * 3.0, z * 3.0) * 7.0 * smoothstep(20.0, 90.0, r)
	out = lerpf(out, minf(dome, MOUNTAIN_PEAK_Y), 1.0 - smoothstep(290.0, MOUNTAIN_RADIUS, r))

	# s = jarak dari kolam ke arah hulu (barat laut), side = jarak menyamping.
	var top: Vector2 = Vector2(WATERFALL_TOP.x, WATERFALL_TOP.z)
	var up: Vector2 = (top - POOL_CENTER).normalized()
	var lip: float = POOL_CENTER.distance_to(top)
	var rel: Vector2 = p - POOL_CENTER
	var s: float = rel.dot(up)
	var side: float = absf(rel.dot(Vector2(-up.y, up.x)))
	var wall: float = (1.0 - smoothstep(30.0, 85.0, side)) * (1.0 - smoothstep(lip + 12.0, lip + 50.0, s)) * smoothstep(-70.0, -30.0, s)
	if wall > 0.0:
		# Profil cekung: paling curam tepat di bawah bibir curug.
		var climb: float = clampf((s - POOL_RADIUS) / (lip - 1.0 - POOL_RADIUS), 0.0, 1.0)
		var face: float = POOL_Y + (WATERFALL_TOP.y - POOL_Y) * pow(climb, 2.2)
		# Undakan batu hanya di kiri-kanan jalur jatuhnya air.
		var level: float = (face - POOL_Y) / 20.0
		var stepped: float = POOL_Y + (floorf(level) + smoothstep(0.35, 0.9, level - floorf(level))) * 20.0
		face = lerpf(face, stepped, smoothstep(14.0, 32.0, side))
		out = lerpf(out, face, wall)

	var pool_d: float = rel.length()
	var apron: float = (1.0 - smoothstep(48.0, 85.0, pool_d)) * (1.0 - smoothstep(POOL_RADIUS, 54.0, s))
	return lerpf(out, POOL_Y, apron)


# Parit 14 m, tanggul landai, dan cekungan kolam tampung.
func _carve_stream_and_pool(x: float, z: float, h: float) -> float:
	var p: Vector2 = Vector2(x, z)
	if not STREAM_BOUNDS.has_point(p):
		return h
	var out: float = h
	var info: Vector2 = _stream_info(p)
	var d: float = info.x
	var channel: float = 1.0e9
	if d < STREAM_REACH:
		var fall: float = clampf((info.y - POOL_RADIUS) / maxf(_stream_shore - POOL_RADIUS, 1.0), 0.0, 1.0)
		var bed: float = lerpf(STREAM_START_Y, STREAM_END_Y, fall)
		var bank: float = bed + 2.5
		if d < STREAM_BANK:
			channel = lerpf(bed, bank, smoothstep(STREAM_HALF, STREAM_BANK, d))
		else:
			channel = lerpf(bank, h, smoothstep(STREAM_BANK, STREAM_REACH, d))
		var outlet: float = (1.0 - smoothstep(STREAM_HALF, STREAM_BANK, d)) * smoothstep(28.0, 40.0, info.y)
		var influence: float = maxf(outlet, smoothstep(30.0, 110.0, info.y))
		var target: float = lerpf(h, channel, influence)
		# Di dekat danau hanya menggali, tidak menimbun tanggul di atas air.
		var lift: float = smoothstep(1.05, 1.3, p.distance_to(LAKE_CENTER) / LAKE_RADIUS)
		out = lerpf(minf(h, target), target, lift)

	var pool_d: float = p.distance_to(POOL_CENTER)
	if pool_d < POOL_RADIUS:
		var bowl: float = lerpf(POOL_FLOOR_Y, POOL_Y, smoothstep(12.0, POOL_RADIUS, pool_d))
		if d < STREAM_BANK and info.y > 20.0:
			bowl = minf(bowl, channel)
		out = bowl
	return out


# Pantai landai lalu dasar laut -6..-9 m di sepanjang seluruh tepi selatan.
func _coast_height(z: float, h: float) -> float:
	if z <= COAST_BLEND_Z:
		return h
	if z < BEACH_START_Z:
		return lerpf(h, 1.8, smoothstep(COAST_BLEND_Z, BEACH_START_Z, z))
	if z < COAST_Z:
		return lerpf(1.8, SEA_LEVEL, (z - BEACH_START_Z) / (COAST_Z - BEACH_START_Z))
	if z < 1265.0:
		return lerpf(SEA_LEVEL, -6.0, smoothstep(COAST_Z, 1265.0, z))
	return lerpf(-6.0, -9.0, smoothstep(1265.0, 1450.0, z))


func _raw_height(x: float, z: float, near: PackedInt32Array) -> float:
	var h: float = _base_height(x, z)

	# Ratakan selebar jalan + bahu tipis, mengikuti profil memanjang yang dihaluskan
	if not near.is_empty():
		var p: Vector2 = Vector2(x, z)
		var total: float = 0.0
		var summed: float = 0.0
		var strongest: float = 0.0
		for s: int in near:
			var a: Vector2 = _seg_a[s]
			var ab: Vector2 = _seg_b[s] - a
			var t: float = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
			var d: float = p.distance_to(a + ab * t)
			var flat: float = _seg_w[s] * 0.5 + ROAD_FLAT
			if d >= flat + ROAD_BLEND:
				continue
			var w: float = 1.0 - smoothstep(flat, flat + ROAD_BLEND, d)
			var weight: float = w * w / (1.0 + d * d * 0.02)
			total += weight
			summed += weight * lerpf(_seg_ha[s], _seg_hb[s], t)
			strongest = maxf(strongest, w)
		if total > 0.0000001:
			h = lerpf(h, summed / total, strongest)

	# Gunung curug, dengan pelindung pelataran candi.
	var natural: float = h
	h = _mountain_height(x, z, h)
	var candi_d: float = Vector2(x, z).distance_to(CANDI_GUARD_CENTER)
	h = lerpf(natural, h, smoothstep(CANDI_GUARD_RADIUS, CANDI_GUARD_RADIUS + 65.0, candi_d))
	h = _coast_height(z, h)

	var rd: float = river_distance(x, z)
	if rd < 130.0:
		h = lerpf(minf(h, 3.0), h, smoothstep(34.0, 130.0, rd))

	# Danau: dasar -8 m, shelf dangkal melandai, lalu pantai
	var t_lake: float = Vector2(x, z).distance_to(LAKE_CENTER) / maxf(LAKE_RADIUS, 1.0)
	if t_lake < 0.62:
		h = -8.0
	elif t_lake < 0.90:
		h = lerpf(-8.0, -1.2, smoothstep(0.62, 0.90, t_lake))
	elif t_lake < 1.10:
		h = lerpf(-1.2, 0.7, smoothstep(0.90, 1.10, t_lake))
	elif t_lake < 1.80:
		h = lerpf(0.7, h, smoothstep(1.10, 1.80, t_lake))

	if rd < 34.0:
		h = minf(h, lerpf(-4.0, h, smoothstep(10.0, 34.0, rd)))

	h = _carve_stream_and_pool(x, z, h)

	var city_d: float = _city_distance(x, z)
	if city_d < 24.0:
		# Pelataran militer tetap 4 m walau masuk radius datar kota.
		var pad_d: float = _rect_distance(x, z, Layout.MILITARY_RECT.grow(8.0))
		var pad_y: float = lerpf(MILITARY_HEIGHT, CITY_HEIGHT, smoothstep(0.0, 40.0, pad_d))
		h = lerpf(pad_y, h, smoothstep(0.0, 24.0, city_d))
	return h


func _build_roads() -> void:
	_seg_a.clear()
	_seg_b.clear()
	_seg_ha.clear()
	_seg_hb.clear()
	_seg_w.clear()
	_collect_roads(Layout.get_highways())


# Menerima polyline Vector2/Vector3, array bersarang, atau Dictionary.
func _collect_roads(item: Variant) -> void:
	if item is Dictionary:
		var d: Dictionary = item
		if d.has("points"):
			_collect_roads(d["points"])
			return
		for keys: Array in [["from", "to"], ["a", "b"], ["start", "end"]]:
			if d.has(keys[0]) and d.has(keys[1]):
				_collect_roads([d[keys[0]], d[keys[1]]])
				return
		return
	if not (item is Array or item is PackedVector2Array or item is PackedVector3Array):
		return
	var points: PackedVector2Array = PackedVector2Array()
	for element: Variant in item:
		if element is Vector2:
			points.append(element)
		elif element is Vector3:
			points.append(Vector2(element.x, element.z))
		else:
			_collect_roads(element)
	if points.size() >= 2:
		_add_road(points)


func _add_road(points: PackedVector2Array) -> void:
	var dense: PackedVector2Array = PackedVector2Array([points[0]])
	for i in range(points.size() - 1):
		var count: int = maxi(1, ceili(points[i].distance_to(points[i + 1]) / ROAD_SAMPLE))
		for k in range(1, count + 1):
			dense.append(points[i].lerp(points[i + 1], float(k) / float(count)))
	var raw: PackedFloat32Array = PackedFloat32Array()
	for p: Vector2 in dense:
		raw.append(maxf(_base_height(p.x, p.y), 1.2))
	var smooth: PackedFloat32Array = PackedFloat32Array()
	for i in range(dense.size()):
		var reach: int = mini(4, mini(i, dense.size() - 1 - i))
		var total: float = 0.0
		for k in range(i - reach, i + reach + 1):
			total += raw[k]
		smooth.append(total / float(reach * 2 + 1))
	for i in range(dense.size() - 1):
		_seg_a.append(dense[i])
		_seg_b.append(dense[i + 1])
		_seg_ha.append(smooth[i])
		_seg_hb.append(smooth[i + 1])
		var mid: Vector2 = dense[i].lerp(dense[i + 1], 0.5)
		var width: float = float(_road_info(mid.x, mid.y).get("width", ROAD_DEFAULT_WIDTH))
		_seg_w.append(clampf(width, 4.0, ROAD_MAX_WIDTH))


func _segments_near(area: Rect2) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for i in range(_seg_a.size()):
		var box: Rect2 = Rect2(_seg_a[i], Vector2.ZERO).expand(_seg_b[i]).grow(0.5)
		if area.intersects(box):
			out.append(i)
	return out


func _color_for(x: float, z: float, h: float, n: Vector3, road_data: Dictionary = {}) -> Color:
	var weights: Dictionary = Layout.get_weights(x, z)
	var color: Color = Color(0.0, 0.0, 0.0)
	var total: float = 0.0
	for key: String in PALETTE:
		var w: float = maxf(float(weights.get(key, 0.0)), 0.0)
		var tint: Color = PALETTE[key]
		color.r += tint.r * w
		color.g += tint.g * w
		color.b += tint.b * w
		total += w
	if total > 0.001:
		color = Color(color.r / total, color.g / total, color.b / total)
	else:
		color = PALETTE["rural"]

	color = _landmark_color(x, z, h, weights, color)

	var near_water: bool = Vector2(x, z).distance_to(LAKE_CENTER) < LAKE_RADIUS * 1.8 or river_distance(x, z) < 110.0
	if near_water:
		color = color.lerp(Color(0.66, 0.58, 0.39), 1.0 - smoothstep(0.6, 1.9, h))
		color = color.lerp(Color(0.33, 0.29, 0.19), 1.0 - smoothstep(-2.5, 0.0, h))

	# Gunung: cokelat zaitun -> batu cokelat-abu -> salju abu hangat
	var rock: Color = Color(0.39, 0.37, 0.27).lerp(Color(0.49, 0.45, 0.39), smoothstep(55.0, 95.0, h))
	var curug: float = 1.0 - smoothstep(300.0, 400.0, Vector2(x, z).distance_to(MOUNTAIN_CENTER))
	color = color.lerp(rock, smoothstep(34.0, 75.0, h) * smoothstep(550.0, 850.0, -z) * (1.0 - curug))
	color = color.lerp(rock, (1.0 - smoothstep(0.70, 0.90, n.y)) * (1.0 - _sand_weight(x, z, h) * 0.7))
	var snow: float = smoothstep(92.0, 128.0, h + _hill_noise.get_noise_2d(x * 4.0, z * 4.0) * 9.0)
	color = color.lerp(Color(0.77, 0.75, 0.72), snow * smoothstep(0.55, 0.85, n.y) * (1.0 - curug))
	color = _curug_color(x, z, h, n, curug, color)

	var broad: float = _hill_noise.get_noise_2d(x * 2.3, z * 2.3) * 0.09
	var fine: float = _base_noise.get_noise_2d(x * 9.0, z * 9.0) * 0.05
	var shade: float = 1.0 + broad + fine
	color = Color(color.r * shade, color.g * shade, color.b * shade)

	# Pasir pantai hangat, meredup menjadi dasar laut.
	var coast: float = smoothstep(1170.0, 1200.0, z)
	if coast > 0.0:
		var sand: Color = Color(0.78, 0.65, 0.42).lerp(Color(0.34, 0.37, 0.29), 1.0 - smoothstep(-5.0, -0.8, h))
		color = color.lerp(sand, coast * (1.0 - smoothstep(2.5, 4.5, h)))

	# Jalan diwarnai terakhir: aspal abu netral, hanya jalan tanah yang cokelat
	var info: Dictionary = road_data if not road_data.is_empty() else _road_info(x, z)
	var road: float = clampf(float(info.get("factor", 0.0)), 0.0, 1.0)
	if road > 0.0:
		if bool(info.get("is_dirt", false)):
			color = color.lerp(Color(0.46, 0.38, 0.26), smoothstep(0.25, 0.95, road) * 0.8)
		else:
			color = color.lerp(Color(0.27, 0.27, 0.27), smoothstep(0.35, 0.95, road) * 0.75)
	return Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0))


# Batu cokelat-abu di lereng curam dan tinggi, lumut hijau gelap di puncak, dasar aliran basah.
func _curug_color(x: float, z: float, h: float, n: Vector3, curug: float, base: Color) -> Color:
	var color: Color = base
	if curug > 0.0:
		var patch: float = clampf(_hill_noise.get_noise_2d(x * 5.0, z * 5.0) * 1.5 + 0.5, 0.0, 1.0)
		var stone: Color = Color(0.40, 0.33, 0.25).lerp(Color(0.50, 0.48, 0.45), patch)
		var forest: Color = Color(0.17, 0.32, 0.12).lerp(Color(0.23, 0.36, 0.15), patch)
		color = color.lerp(forest, curug * 0.85)
		var steep: float = 1.0 - smoothstep(0.66, 0.86, n.y)
		var high: float = smoothstep(55.0, 90.0, h)
		color = color.lerp(stone, curug * maxf(steep, high * 0.75))
		var moss: float = smoothstep(100.0, 122.0, h) * smoothstep(0.55, 0.80, n.y)
		color = color.lerp(Color(0.11, 0.23, 0.10), curug * moss)
	var p: Vector2 = Vector2(x, z)
	if STREAM_BOUNDS.has_point(p):
		var wet: float = 1.0 - smoothstep(STREAM_HALF, STREAM_BANK, _stream_info(p).x)
		wet = maxf(wet, 1.0 - smoothstep(POOL_RADIUS, POOL_RADIUS + 10.0, p.distance_to(POOL_CENTER)))
		color = color.lerp(Color(0.34, 0.32, 0.24), wet * 0.85)
	return color


# 1 di dalam setengah radius, memudar halus sampai 0 di tepi. 0 bila landmark belum ada.
func _spot(x: float, z: float, center: Vector2, radius: float) -> float:
	if not center.is_finite():
		return 0.0
	var dist: float = Vector2(x, z).distance_to(center)
	if dist >= radius * 1.3:
		return 0.0
	var d: float = dist + _base_noise.get_noise_2d(x * 5.0, z * 5.0) * radius * 0.2
	return 1.0 - smoothstep(radius * 0.5, radius, d)


func _landmark_color(x: float, z: float, h: float, weights: Dictionary, base: Color) -> Color:
	var color: Color = base
	var patch: float = clampf(_hill_noise.get_noise_2d(x * 6.0, z * 6.0) * 1.4 + 0.5, 0.0, 1.0)

	# Sabana kering: petak jerami
	var savanna: float = clampf(float(weights.get("savanna", 0.0)), 0.0, 1.0)
	color = color.lerp(Color(0.64, 0.54, 0.29), savanna * patch * 0.6)

	# Pasir oasis lembap
	color = color.lerp(Color(0.46, 0.37, 0.22), _spot(x, z, _oasis, 95.0) * 0.85)

	# Batu berlumut di sekitar candi
	var moss: Color = Color(0.34, 0.36, 0.30).lerp(Color(0.20, 0.31, 0.13), patch)
	color = color.lerp(moss, _spot(x, z, _candi, 90.0) * 0.85)

	# Kerikil militer di dalam pagar dan depan gerbang
	var yard: float = 1.0 - smoothstep(0.0, 35.0, _rect_distance(x, z, Layout.MILITARY_RECT))
	var gravel: float = maxf(yard * 0.65, _spot(x, z, _mil_gate, 50.0) * 0.8)
	color = color.lerp(Color(0.45, 0.43, 0.37).lerp(Color(0.54, 0.51, 0.44), patch), gravel)

	# Pantai danau, hanya di dekat permukaan air
	var beach: float = _spot(x, z, _beach, 70.0) * (1.0 - smoothstep(2.0, 4.0, h))
	return color.lerp(Color(0.68, 0.60, 0.41), beach * 0.85)


func _sand_weight(x: float, z: float, h: float) -> float:
	var d: float = _rect_distance(x, z, DESERT_RECT)
	return (1.0 - smoothstep(0.0, 110.0, d)) * smoothstep(0.6, 1.6, h)


# Blok 2x2 yang nyaris datar jadi 2 segitiga; sisanya tetap resolusi visual.
func _collision_faces(verts: PackedVector3Array, cells: int) -> PackedVector3Array:
	var faces: PackedVector3Array = PackedVector3Array()
	var row: int = cells + 1
	for j in range(0, cells, 2):
		for i in range(0, cells, 2):
			var a: int = j * row + i
			var ya: float = verts[a].y
			var yb: float = verts[a + 2].y
			var yc: float = verts[a + 2 * row].y
			var yd: float = verts[a + 2 * row + 2].y
			if absf(verts[a + 1].y - (ya + yb) * 0.5) <= COLLIDER_TOL and absf(verts[a + row].y - (ya + yc) * 0.5) <= COLLIDER_TOL and absf(verts[a + row + 1].y - (yb + yc) * 0.5) <= COLLIDER_TOL and absf(verts[a + row + 2].y - (yb + yd) * 0.5) <= COLLIDER_TOL and absf(verts[a + 2 * row + 1].y - (yc + yd) * 0.5) <= COLLIDER_TOL:
				for k: int in [a, a + 2, a + 2 * row, a + 2, a + 2 * row + 2, a + 2 * row]:
					faces.append(verts[k])
				continue
			for q: int in [a, a + 1, a + row, a + row + 1]:
				for k: int in [q, q + 1, q + row, q + 1, q + row + 1, q + row]:
					faces.append(verts[k])
	return faces


func _build_chunk(cx: int, cz: int, mat: Material) -> StaticBody3D:
	var cells: int = _cells_for(cx, cz)
	var step: float = CHUNK_SIZE / float(cells)
	var center: Vector2 = _chunk_center(cx, cz)
	var heights: PackedFloat32Array = _chunks[cz * CHUNKS + cx]
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	var low: float = 1.0e9
	var high: float = -1.0e9
	for j in range(cells + 1):
		for i in range(cells + 1):
			var x: float = -WORLD_HALF + cx * CHUNK_SIZE + i * step
			var z: float = -WORLD_HALF + cz * CHUNK_SIZE + j * step
			var h: float = heights[j * (cells + 1) + i]
			if not is_finite(h):
				h = CITY_HEIGHT
				heights[j * (cells + 1) + i] = h
				_chunks[cz * CHUNKS + cx][j * (cells + 1) + i] = h
			var e: float = NORMAL_STEP
			var n: Vector3 = Vector3(_lookup(x - e, z) - _lookup(x + e, z), 2.0 * e, _lookup(x, z - e) - _lookup(x, z + e)).normalized()
			low = minf(low, h)
			high = maxf(high, h)
			verts.append(Vector3(x - center.x, h, z - center.y))
			normals.append(n)
			var road_info: Dictionary = _road_info(x, z)
			var color: Color = _color_for(x, z, h, n, road_info)
			var damp: float = _spot(x, z, _oasis, 95.0)
			var paved: float = clampf(float(road_info.get("factor", 0.0)), 0.0, 1.0)
			var beach_sand: float = smoothstep(1190.0, 1210.0, z) * smoothstep(-1.0, 0.2, h) * 0.6
			color.a = maxf(_sand_weight(x, z, h), beach_sand) * (1.0 - damp * 0.7) * (1.0 - paved)
			# Fake AO: cekungan lebih gelap, punggung bukit lebih terang.
			var around: float = (_lookup(x - 20.0, z) + _lookup(x + 20.0, z) + _lookup(x, z - 20.0) + _lookup(x, z + 20.0)) * 0.25
			var ao: float = clampf(1.0 - (around - h) * 0.06, 0.78, 1.08)
			color = Color(minf(color.r * ao, 1.0), minf(color.g * ao, 1.0), minf(color.b * ao, 1.0), color.a)
			colors.append(color)
	for j in range(cells):
		for i in range(cells):
			var a: int = j * (cells + 1) + i
			var b: int = a + 1
			var c: int = a + cells + 1
			var d: int = c + 1
			for k: int in [a, b, c, b, d, c]:
				indices.append(k)
	var faces: PackedVector3Array = _collision_faces(verts, cells)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)

	var body: StaticBody3D = StaticBody3D.new()
	body.name = "Chunk_%d_%d" % [cx, cz]
	body.position = Vector3(center.x, 0.0, center.y)
	body.collision_layer = 1
	body.collision_mask = 0
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.visibility_range_end = VISIBLE_END
	mi.visibility_range_end_margin = 20.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	# Lantai pengaman: balok tebal di bawah titik terendah agar drone tidak jatuh tanpa dasar.
	var floor_box: BoxShape3D = BoxShape3D.new()
	floor_box.size = Vector3(CHUNK_SIZE, FLOOR_THICKNESS, CHUNK_SIZE)
	var floor_col: CollisionShape3D = CollisionShape3D.new()
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, low - 1.0 - FLOOR_THICKNESS * 0.5, 0.0)
	body.add_child(floor_col)
	return body
