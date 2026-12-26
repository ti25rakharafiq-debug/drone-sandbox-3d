class_name ForestWaterBuilder
extends RefCounted
# Akun 9 - hutan, batu, danau/sungai, dermaga, menara, base militer.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TREE_COUNT: int = 850
const ROCK_COUNT: int = 220
const FOREST_SPAWN: Vector2 = Vector2(-430.0, -390.0)
const MIL_Y: float = 4.0

var _mats: Dictionary = {}


func build(world_seed: int, terrain: TerrainB) -> Node3D:
    var rng: RandomNumberGenerator = RandomNumberGenerator.new()
    rng.seed = world_seed + 202
    var root: Node3D = Node3D.new()
    root.name = "ForestWater"
    _build_trees(root, rng, world_seed, terrain)
    _build_rocks(root, rng, world_seed, terrain)
    _build_water(root)
    _build_dock(root)
    _build_tower(root, Vector2(-640.0, -520.0), world_seed, terrain)
    _build_tower(root, Vector2(520.0, -600.0), world_seed, terrain)
    _build_military(root)
    return root


func get_lake_info() -> Dictionary:
    return {"center": Vector3(-480.0, 0.0, 320.0), "radius": 170.0, "surface_y": 0.0}


func get_military_bounds() -> Rect2:
    return Rect2(300.0, 160.0, 360.0, 360.0)


func get_tank_patrol_routes() -> Array:
    return [
        PackedVector3Array([Vector3(340, MIL_Y, 230), Vector3(600, MIL_Y, 230), Vector3(600, MIL_Y, 450), Vector3(340, MIL_Y, 450)]),
        PackedVector3Array([Vector3(400, MIL_Y, 280), Vector3(550, MIL_Y, 280), Vector3(550, MIL_Y, 400), Vector3(400, MIL_Y, 400)])
    ]


func _mat(color: Color) -> StandardMaterial3D:
    var key: String = color.to_html()
    if not _mats.has(key):
        var m: StandardMaterial3D = StandardMaterial3D.new()
        m.albedo_color = color
        m.roughness = 0.9
        _mats[key] = m
    return _mats[key]


func _box(parent: Node3D, pos: Vector3, size: Vector3, color: Color, solid: bool = true) -> Node3D:
    var mesh: BoxMesh = BoxMesh.new()
    mesh.size = size
    mesh.material = _mat(color)
    var mi: MeshInstance3D = MeshInstance3D.new()
    mi.mesh = mesh
    if not solid:
        mi.position = pos
        parent.add_child(mi)
        return mi
    var body: StaticBody3D = StaticBody3D.new()
    body.position = pos
    body.collision_layer = 1
    body.collision_mask = 0
    body.add_child(mi)
    var shape: BoxShape3D = BoxShape3D.new()
    shape.size = size
    var col: CollisionShape3D = CollisionShape3D.new()
    col.shape = shape
    body.add_child(col)
    parent.add_child(body)
    return body


func _cylinder(radius: float, height: float, color: Color, top: float = -1.0, segments: int = 8) -> CylinderMesh:
    var mesh: CylinderMesh = CylinderMesh.new()
    mesh.bottom_radius = radius
    mesh.top_radius = radius if top < 0.0 else top
    mesh.height = height
    mesh.radial_segments = segments
    mesh.rings = 1
    mesh.material = _mat(color)
    return mesh


func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array) -> void:
    if xforms.is_empty():
        return
    var mm: MultiMesh = MultiMesh.new()
    mm.transform_format = MultiMesh.TRANSFORM_3D
    mm.mesh = mesh
    mm.instance_count = xforms.size()
    for i in range(xforms.size()):
        mm.set_instance_transform(i, xforms[i])
    var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
    node.multimesh = mm
    parent.add_child(node)


func _tree_mesh() -> ArrayMesh:
    var trunk: SurfaceTool = SurfaceTool.new()
    trunk.append_from(_cylinder(0.45, 4.0, Color.WHITE, 0.3, 6), 0, Transform3D(Basis(), Vector3(0.0, 2.0, 0.0)))
    var mesh: ArrayMesh = trunk.commit()
    var leaves: SurfaceTool = SurfaceTool.new()
    var cones: Array[Vector3] = [Vector3(3.0, 4.5, 4.5), Vector3(2.3, 4.0, 6.7), Vector3(1.6, 3.5, 8.8)]
    for c: Vector3 in cones:
        leaves.append_from(_cylinder(c.x, c.y, Color.WHITE, 0.0, 7), 0, Transform3D(Basis(), Vector3(0.0, c.z, 0.0)))
    leaves.commit(mesh)
    mesh.surface_set_material(0, _mat(Color(0.33, 0.21, 0.12)))
    mesh.surface_set_material(1, _mat(Color(0.09, 0.30, 0.15)))
    return mesh


func _can_place_tree(x: float, z: float, world_seed: int, terrain: TerrainB) -> bool:
    if absf(x) < 300.0 and absf(z) < 300.0:
        return false
    if x > 270.0 and x < 690.0 and z > 130.0 and z < 550.0:
        return false
    if Vector2(x, z).distance_to(Vector2(-480.0, 320.0)) < 215.0:
        return false
    if TerrainB.river_distance(x, z) < 32.0:
        return false
    if Vector2(x, z).distance_to(FOREST_SPAWN) < 16.0:
        return false
    var h: float = terrain.sample_height(x, z, world_seed)
    if h < 1.2 or h > 95.0:
        return false
    return terrain.sample_normal(x, z, world_seed).y > 0.75


func _build_trees(root: Node3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
    var positions: Array[Vector3] = []
    var attempts: int = 0
    # Gugus dekat spawn hutan
    while positions.size() < 50 and attempts < 1000:
        attempts += 1
        var a: float = rng.randf() * TAU
        var r: float = rng.randf_range(16.0, 70.0)
        var p: Vector2 = FOREST_SPAWN + Vector2(cos(a), sin(a)) * r
        if _can_place_tree(p.x, p.y, world_seed, terrain):
            positions.append(Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed), p.y))
    attempts = 0
    while positions.size() < TREE_COUNT and attempts < 20000:
        attempts += 1
        var x: float = rng.randf_range(-1010.0, 1010.0)
        var z: float = rng.randf_range(-1010.0, 1010.0)
        var forest: bool = z < -300.0 or x < -300.0
        if not forest and rng.randf() > 0.1:
            continue
        if _can_place_tree(x, z, world_seed, terrain):
            positions.append(Vector3(x, terrain.sample_height(x, z, world_seed), z))

    var buckets: Array = [[], [], [], []]
    var body: StaticBody3D = StaticBody3D.new()
    body.name = "TreeColliders"
    body.collision_layer = 1
    body.collision_mask = 0
    root.add_child(body)
    var shape: CylinderShape3D = CylinderShape3D.new()
    shape.radius = 0.6
    shape.height = 8.0
    var colliders: int = 0
    for p: Vector3 in positions:
        var s: float = rng.randf_range(0.75, 1.5)
        var basis: Basis = Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s, s))
        var bucket: int = (1 if p.x >= 0.0 else 0) + (2 if p.z >= 0.0 else 0)
        buckets[bucket].append(Transform3D(basis, p - Vector3(0.0, 0.3, 0.0)))
        if colliders < 70 and Vector2(p.x, p.z).distance_to(FOREST_SPAWN) < 90.0:
            var col: CollisionShape3D = CollisionShape3D.new()
            col.shape = shape
            col.position = p + Vector3(0.0, 4.0, 0.0)
            body.add_child(col)
            colliders += 1
    var mesh: ArrayMesh = _tree_mesh()
    for list: Array in buckets:
        _multimesh(root, mesh, list)


func _build_rocks(root: Node3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
    var xforms: Array = []
    var attempts: int = 0
    while xforms.size() < ROCK_COUNT and attempts < 4000:
        attempts += 1
        var x: float = rng.randf_range(-1000.0, 1000.0)
        var z: float = rng.randf_range(-1000.0, -310.0)
        var h: float = terrain.sample_height(x, z, world_seed)
        if h < 14.0 or Vector2(x, z).distance_to(FOREST_SPAWN) < 20.0:
            continue
        var scale_v: Vector3 = Vector3(rng.randf_range(1.0, 4.0), rng.randf_range(0.8, 3.0), rng.randf_range(1.0, 4.0))
        var basis: Basis = Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(scale_v)
        xforms.append(Transform3D(basis, Vector3(x, h, z)))
    var mesh: SphereMesh = SphereMesh.new()
    mesh.radius = 1.0
    mesh.height = 2.0
    mesh.radial_segments = 6
    mesh.rings = 3
    mesh.material = _mat(Color(0.40, 0.39, 0.38))
    _multimesh(root, mesh, xforms)


func _build_water(root: Node3D) -> void:
    var st: SurfaceTool = SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    st.set_normal(Vector3.UP)
    var center: Vector3 = Vector3(-480.0, 0.0, 320.0)
    var segments: int = 64
    for i in range(segments):
        var a0: float = TAU * i / segments
        var a1: float = TAU * (i + 1) / segments
        st.add_vertex(center)
        st.add_vertex(center + Vector3(cos(a0), 0.0, sin(a0)) * 194.0)
        st.add_vertex(center + Vector3(cos(a1), 0.0, sin(a1)) * 194.0)
    var z: float = 510.0
    while z < 1024.0:
        var z2: float = minf(z + 16.0, 1024.0)
        var a: Vector3 = Vector3(TerrainB.river_x(z) - 27.0, 0.0, z)
        var b: Vector3 = Vector3(TerrainB.river_x(z) + 27.0, 0.0, z)
        var c: Vector3 = Vector3(TerrainB.river_x(z2) - 27.0, 0.0, z2)
        var d: Vector3 = Vector3(TerrainB.river_x(z2) + 27.0, 0.0, z2)
        for v: Vector3 in [a, b, c, b, d, c]:
            st.add_vertex(v)
        z = z2
    var mat: StandardMaterial3D = StandardMaterial3D.new()
    mat.albedo_color = Color(0.08, 0.35, 0.65, 0.72)
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    mat.roughness = 0.08
    mat.metallic = 0.3
    mat.cull_mode = BaseMaterial3D.CULL_DISABLED
    var water: MeshInstance3D = MeshInstance3D.new()
    water.name = "Water"
    water.mesh = st.commit()
    water.material_override = mat
    water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    root.add_child(water)


func _build_dock(root: Node3D) -> void:
    var wood: Color = Color(0.45, 0.30, 0.16)
    _box(root, Vector3(-307.0, 0.8, 320.0), Vector3(48.0, 0.3, 6.0), wood)
    for i in range(6):
        for side: float in [-2.6, 2.6]:
            _box(root, Vector3(-329.0 + i * 8.0, -1.5, 320.0 + side), Vector3(0.5, 5.0, 0.5), wood, false)


func _build_tower(root: Node3D, at: Vector2, world_seed: int, terrain: TerrainB) -> void:
    var h: float = terrain.sample_height(at.x, at.y, world_seed)
    var wood: Color = Color(0.40, 0.27, 0.15)
    for ox: float in [-2.5, 2.5]:
        for oz: float in [-2.5, 2.5]:
            _box(root, Vector3(at.x + ox, h + 6.0, at.y + oz), Vector3(0.5, 20.0, 0.5), wood)
    _box(root, Vector3(at.x, h + 16.0, at.y), Vector3(8.0, 0.5, 8.0), wood)
    _box(root, Vector3(at.x, h + 20.0, at.y), Vector3(9.0, 0.6, 9.0), Color(0.45, 0.14, 0.10))
    for ox: float in [-3.5, 3.5]:
        for oz: float in [-3.5, 3.5]:
            _box(root, Vector3(at.x + ox, h + 18.0, at.y + oz), Vector3(0.3, 3.6, 0.3), wood, false)


func _build_military(root: Node3D) -> void:
    var concrete: Color = Color(0.52, 0.52, 0.50)
    var wall: Color = Color(0.38, 0.40, 0.34)
    _box(root, Vector3(480.0, MIL_Y - 0.01, 340.0), Vector3(360.0, 0.08, 360.0), concrete, false)
    # Perimeter, gerbang 30 m di sisi barat
    _box(root, Vector3(480.0, MIL_Y + 1.75, 160.0), Vector3(360.0, 3.5, 1.0), wall)
    _box(root, Vector3(480.0, MIL_Y + 1.75, 520.0), Vector3(360.0, 3.5, 1.0), wall)
    _box(root, Vector3(660.0, MIL_Y + 1.75, 340.0), Vector3(1.0, 3.5, 360.0), wall)
    _box(root, Vector3(300.0, MIL_Y + 1.75, 242.5), Vector3(1.0, 3.5, 165.0), wall)
    _box(root, Vector3(300.0, MIL_Y + 1.75, 437.5), Vector3(1.0, 3.5, 165.0), wall)
    # Barak
    for x: float in [360.0, 420.0, 480.0]:
        _box(root, Vector3(x, MIL_Y + 4.0, 188.0), Vector3(40.0, 8.0, 20.0), Color(0.36, 0.42, 0.26))
        _box(root, Vector3(x, MIL_Y + 8.4, 188.0), Vector3(42.0, 0.8, 22.0), Color(0.22, 0.24, 0.20), false)
    # Tangki bahan bakar
    for z: float in [210.0, 240.0, 270.0]:
        var body: StaticBody3D = StaticBody3D.new()
        body.position = Vector3(632.0, MIL_Y + 5.0, z)
        body.collision_layer = 1
        body.collision_mask = 0
        var mi: MeshInstance3D = MeshInstance3D.new()
        mi.mesh = _cylinder(9.0, 10.0, Color(0.75, 0.10, 0.08), -1.0, 16)
        body.add_child(mi)
        var shape: CylinderShape3D = CylinderShape3D.new()
        shape.radius = 9.0
        shape.height = 10.0
        var col: CollisionShape3D = CollisionShape3D.new()
        col.shape = shape
        body.add_child(col)
        root.add_child(body)
    # Helipad H
    var pad: MeshInstance3D = MeshInstance3D.new()
    pad.mesh = _cylinder(18.0, 0.1, Color(0.20, 0.21, 0.22), -1.0, 32)
    pad.position = Vector3(605.0, MIL_Y + 0.06, 490.0)
    root.add_child(pad)
    var white: Color = Color(0.96, 0.96, 0.92)
    for ox: float in [-5.0, 5.0]:
        _box(root, Vector3(605.0 + ox, MIL_Y + 0.13, 490.0), Vector3(2.0, 0.05, 16.0), white, false)
    _box(root, Vector3(605.0, MIL_Y + 0.13, 490.0), Vector3(8.0, 0.05, 2.0), white, false)
    # Bunker dan menara radar
    _box(root, Vector3(345.0, MIL_Y + 2.5, 492.0), Vector3(30.0, 5.0, 24.0), wall)
    _box(root, Vector3(632.0, MIL_Y + 12.0, 182.0), Vector3(5.0, 24.0, 5.0), concrete)
    var dish: MeshInstance3D = MeshInstance3D.new()
    dish.mesh = _cylinder(1.0, 2.5, white, 7.0, 16)
    dish.position = Vector3(632.0, MIL_Y + 26.0, 182.0)
    dish.rotation_degrees = Vector3(50.0, -35.0, 0.0)
    root.add_child(dish)
