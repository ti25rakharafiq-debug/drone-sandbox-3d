class_name TerrainChunkBuilder
extends RefCounted
# Terrain 2048x2048. sample_height() identik dengan permukaan mesh dan collision.

const WORLD_HALF: float = 1024.0
const CELL: float = 8.0
const GRID: int = 256
const CHUNKS: int = 8
const CITY_HEIGHT: float = 2.0
const MILITARY_HEIGHT: float = 4.0
const LAKE_CENTER: Vector2 = Vector2(-480.0, 320.0)
const LAKE_RADIUS: float = 170.0
const DESERT_RECT: Rect2 = Rect2(320.0, -760.0, 460.0, 460.0)
const DESERT_CAMP: Vector2 = Vector2(550.0, -530.0)

var _seed: int = 0
var _ready: bool = false
var _heights: PackedFloat32Array = PackedFloat32Array()
var _base_noise: FastNoiseLite
var _hill_noise: FastNoiseLite
var _peak_noise: FastNoiseLite


static func river_x(z: float) -> float:
    return LAKE_CENTER.x + 40.0 * sin((z - LAKE_CENTER.y) / 110.0)


static func river_distance(x: float, z: float) -> float:
    if z < 430.0:
        return 1.0e9
    return absf(x - river_x(z))


func sample_height(x: float, z: float, world_seed: int) -> float:
    _ensure(world_seed)
    var gx: float = clampf((x + WORLD_HALF) / CELL, 0.0, float(GRID) - 0.001)
    var gz: float = clampf((z + WORLD_HALF) / CELL, 0.0, float(GRID) - 0.001)
    var ix: int = int(gx)
    var iz: int = int(gz)
    var fx: float = gx - float(ix)
    var fz: float = gz - float(iz)
    if fx + fz <= 1.0:
        var h00: float = _grid_h(ix, iz)
        return h00 + (_grid_h(ix + 1, iz) - h00) * fx + (_grid_h(ix, iz + 1) - h00) * fz
    var h11: float = _grid_h(ix + 1, iz + 1)
    return h11 + (_grid_h(ix, iz + 1) - h11) * (1.0 - fx) + (_grid_h(ix + 1, iz) - h11) * (1.0 - fz)


func sample_normal(x: float, z: float, world_seed: int) -> Vector3:
    var e: float = 2.0
    var hl: float = sample_height(x - e, z, world_seed)
    var hr: float = sample_height(x + e, z, world_seed)
    var hu: float = sample_height(x, z - e, world_seed)
    var hd: float = sample_height(x, z + e, world_seed)
    return Vector3(hl - hr, 2.0 * e, hu - hd).normalized()


func get_zone_at(x: float, z: float) -> String:
    if Vector2(x, z).distance_to(LAKE_CENTER) <= LAKE_RADIUS or river_distance(x, z) <= 26.0:
        return "lake"
    if x >= 300.0 and x <= 660.0 and z >= 160.0 and z <= 520.0:
        return "military"
    if DESERT_RECT.has_point(Vector2(x, z)):
        return "desert"
    if absf(x) <= 260.0 and absf(z) <= 260.0:
        return "city"
    if z < -300.0 or x < -300.0:
        return "forest"
    return "plains"


func build(world_seed: int) -> Node3D:
    _ensure(world_seed)
    var root: Node3D = Node3D.new()
    root.name = "Terrain"
    var mat: StandardMaterial3D = StandardMaterial3D.new()
    mat.vertex_color_use_as_albedo = true
    mat.vertex_color_is_srgb = true
    mat.roughness = 0.95
    for cz in range(CHUNKS):
        for cx in range(CHUNKS):
            root.add_child(_build_chunk(cx, cz, mat))
    return root


func _ensure(world_seed: int) -> void:
    if _ready and world_seed == _seed:
        return
    _seed = world_seed
    _base_noise = _make_noise(world_seed, 0.006, 3)
    _hill_noise = _make_noise(world_seed + 11, 0.0045, 4)
    _peak_noise = _make_noise(world_seed + 29, 0.0032, 4)
    _heights.resize((GRID + 1) * (GRID + 1))
    for iz in range(GRID + 1):
        for ix in range(GRID + 1):
            _heights[iz * (GRID + 1) + ix] = _raw_height(-WORLD_HALF + ix * CELL, -WORLD_HALF + iz * CELL)
    _ready = true


func _make_noise(s: int, freq: float, octaves: int) -> FastNoiseLite:
    var n: FastNoiseLite = FastNoiseLite.new()
    n.seed = s
    n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
    n.frequency = freq
    n.fractal_octaves = octaves
    return n


func _grid_h(ix: int, iz: int) -> float:
    return _heights[clampi(iz, 0, GRID) * (GRID + 1) + clampi(ix, 0, GRID)]


func _rect_distance(x: float, z: float, x0: float, x1: float, z0: float, z1: float) -> float:
    var dx: float = maxf(maxf(x0 - x, x - x1), 0.0)
    var dz: float = maxf(maxf(z0 - z, z - z1), 0.0)
    return Vector2(dx, dz).length()


func _dune_height(x: float, z: float) -> float:
    var warp: float = _base_noise.get_noise_2d(x, z) * 28.0
    var wave: float = 1.0 - absf(sin((x * 0.8 + z * 0.5 + warp) / 26.0))
    var swell: float = _hill_noise.get_noise_2d(x * 1.5, z * 1.5) * 0.5 + 0.5
    var h: float = 4.0 + wave * wave * 9.0 + swell * 7.0
    # Lapangan rata untuk tenda dan target latihan
    var camp_d: float = Vector2(x, z).distance_to(DESERT_CAMP)
    return lerpf(7.0, h, smoothstep(55.0, 95.0, camp_d))


func _raw_height(x: float, z: float) -> float:
    var h: float = maxf(3.0 + _base_noise.get_noise_2d(x, z) * 3.0, 0.8)

    # Perbukitan utara dan barat
    var hill_mask: float = maxf(smoothstep(270.0, 420.0, -z), smoothstep(280.0, 440.0, -x))
    var hill: float = 5.0 + (_hill_noise.get_noise_2d(x, z) * 0.5 + 0.5) * 36.0
    h = lerpf(h, hill, hill_mask)

    # Pegunungan di utara
    var mountain_mask: float = smoothstep(350.0, 680.0, -z)
    if mountain_mask > 0.0:
        var ridge: float = 1.0 - absf(_peak_noise.get_noise_2d(x, z))
        h = minf(h + pow(ridge, 3.0) * 115.0 * mountain_mask, 140.0)

    # Gurun menimpa pegunungan, dengan tepi transisi 70 m
    var desert_d: float = _rect_distance(x, z, DESERT_RECT.position.x, DESERT_RECT.end.x, DESERT_RECT.position.y, DESERT_RECT.end.y)
    if desert_d < 70.0:
        h = lerpf(_dune_height(x, z), h, smoothstep(0.0, 70.0, desert_d))

    # Plateau kota dan base militer
    var city_d: float = _rect_distance(x, z, -268.0, 268.0, -268.0, 268.0)
    h = lerpf(CITY_HEIGHT, h, smoothstep(0.0, 90.0, city_d))
    var mil_d: float = _rect_distance(x, z, 292.0, 668.0, 152.0, 528.0)
    h = lerpf(MILITARY_HEIGHT, h, smoothstep(0.0, 80.0, mil_d))

    # Lembah sungai ke selatan
    var rd: float = river_distance(x, z)
    if rd < 110.0:
        h = lerpf(minf(h, 3.0), h, smoothstep(30.0, 110.0, rd))

    # Cekungan danau: dasar -8 m, tepi sedikit di atas air
    var d: float = Vector2(x, z).distance_to(LAKE_CENTER)
    if d < 196.0:
        h = lerpf(-8.0, 0.6, smoothstep(155.0, 196.0, d))
    elif d < 320.0:
        h = lerpf(0.6, h, smoothstep(196.0, 320.0, d))

    if rd < 34.0:
        h = minf(h, lerpf(-4.0, h, smoothstep(10.0, 34.0, rd)))

    # Kunci ulang plateau kota setelah blending tepi danau
    if city_d < 24.0:
        h = lerpf(CITY_HEIGHT, h, smoothstep(0.0, 24.0, city_d))
    return h


func _color_for(x: float, z: float, h: float, n: Vector3) -> Color:
    if h < -0.5:
        return Color(0.45, 0.40, 0.28)
    if h < 1.2:
        return Color(0.82, 0.74, 0.50)
    var shade: float = _hill_noise.get_noise_2d(x * 3.0, z * 3.0) * 0.05
    if DESERT_RECT.grow(35.0).has_point(Vector2(x, z)):
        var light: float = clampf((h - 4.0) / 18.0, 0.0, 1.0)
        return Color(0.80, 0.58, 0.32).lerp(Color(0.95, 0.80, 0.52), light)
    if h > 100.0 and n.y > 0.55:
        return Color(0.94, 0.95, 0.98)
    if n.y < 0.78 or h > 90.0:
        return Color(0.45, 0.44, 0.43)
    if absf(x) <= 268.0 and absf(z) <= 268.0:
        return Color(0.38, 0.46, 0.34)
    if z < -300.0 or x < -300.0:
        return Color(0.17 + shade, 0.36 + shade, 0.15)
    return Color(0.33 + shade, 0.52 + shade, 0.22)


func _build_chunk(cx: int, cz: int, mat: Material) -> StaticBody3D:
    var cells: int = 32
    var verts: PackedVector3Array = PackedVector3Array()
    var normals: PackedVector3Array = PackedVector3Array()
    var colors: PackedColorArray = PackedColorArray()
    var indices: PackedInt32Array = PackedInt32Array()
    for j in range(cells + 1):
        for i in range(cells + 1):
            var ix: int = cx * cells + i
            var iz: int = cz * cells + j
            var x: float = -WORLD_HALF + ix * CELL
            var z: float = -WORLD_HALF + iz * CELL
            var h: float = _grid_h(ix, iz)
            var n: Vector3 = Vector3(_grid_h(ix - 1, iz) - _grid_h(ix + 1, iz), 2.0 * CELL, _grid_h(ix, iz - 1) - _grid_h(ix, iz + 1)).normalized()
            verts.append(Vector3(x, h, z))
            normals.append(n)
            colors.append(_color_for(x, z, h, n))
    var faces: PackedVector3Array = PackedVector3Array()
    for j in range(cells):
        for i in range(cells):
            var a: int = j * (cells + 1) + i
            var b: int = a + 1
            var c: int = a + cells + 1
            var d: int = c + 1
            for k: int in [a, b, c, b, d, c]:
                indices.append(k)
                faces.append(verts[k])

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
    body.collision_layer = 1
    body.collision_mask = 0
    var mi: MeshInstance3D = MeshInstance3D.new()
    mi.mesh = mesh
    body.add_child(mi)
    var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
    shape.set_faces(faces)
    var col: CollisionShape3D = CollisionShape3D.new()
    col.shape = shape
    body.add_child(col)
    return body
