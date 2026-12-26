class_name CityBuilder
extends RefCounted
# Akun 9 - kota grid: jalan 14 m, trotoar, gedung, lampu, taman, billboard.

const ROADS: Array[float] = [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const ROAD_WIDTH: float = 14.0
const GROUND_Y: float = 2.0
const PARK_CENTER: Vector2 = Vector2(40.0, 40.0)

const WINDOW_SHADER: String = """
shader_type spatial;
uniform vec3 facade : source_color;
uniform vec3 glass : source_color;
varying vec3 wpos;
varying vec3 wnrm;
void vertex() {
    wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    wnrm = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}
void fragment() {
    float side = step(abs(wnrm.y), 0.5);
    float u = abs(wnrm.x) > 0.5 ? wpos.z : wpos.x;
    vec2 cell = vec2(u / 3.0, (wpos.y - 2.0) / 3.5);
    vec2 f = fract(cell);
    float win = step(0.2, f.x) * step(f.x, 0.8) * step(0.25, f.y) * step(f.y, 0.8) * side;
    float lit = step(0.7, fract(sin(dot(floor(cell), vec2(12.9898, 78.233))) * 43758.5453));
    ALBEDO = mix(facade, glass, win);
    EMISSION = vec3(1.0, 0.85, 0.5) * win * lit * 0.35;
    ROUGHNESS = mix(0.9, 0.2, win);
}
"""

var _mats: Dictionary = {}


func get_road_waypoints() -> Array[Vector3]:
    var points: Array[Vector3] = []
    for x: float in ROADS:
        for z: float in ROADS:
            points.append(Vector3(x, GROUND_Y + 0.1, z))
    return points


func build(world_seed: int) -> Dictionary:
    var rng: RandomNumberGenerator = RandomNumberGenerator.new()
    rng.seed = world_seed + 101
    var root: Node3D = Node3D.new()
    root.name = "City"
    var slots: Array = []
    var sidewalks: Array = []
    _build_roads(root)
    _build_blocks(root, rng, slots, sidewalks)
    _build_lamps(root)
    return {
        "root": root,
        "road_grid_coords": ROADS.duplicate(),
        "building_slots": slots,
        "sidewalk_segments": sidewalks
    }


func _mat(color: Color, emission: float = 0.0) -> StandardMaterial3D:
    var key: String = "%s_%s" % [color.to_html(), emission]
    if not _mats.has(key):
        var m: StandardMaterial3D = StandardMaterial3D.new()
        m.albedo_color = color
        m.roughness = 0.85
        if emission > 0.0:
            m.emission_enabled = true
            m.emission = color
            m.emission_energy_multiplier = emission
        _mats[key] = m
    return _mats[key]


func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
    var mesh: BoxMesh = BoxMesh.new()
    mesh.size = size
    mesh.material = mat
    var mi: MeshInstance3D = MeshInstance3D.new()
    mi.mesh = mesh
    mi.position = pos
    parent.add_child(mi)
    return mi


func _solid(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> StaticBody3D:
    var body: StaticBody3D = StaticBody3D.new()
    body.position = pos
    body.collision_layer = 1
    body.collision_mask = 0
    parent.add_child(body)
    _box(body, Vector3.ZERO, size, mat)
    var shape: BoxShape3D = BoxShape3D.new()
    shape.size = size
    var col: CollisionShape3D = CollisionShape3D.new()
    col.shape = shape
    body.add_child(col)
    return body


func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array[Transform3D]) -> void:
    var mm: MultiMesh = MultiMesh.new()
    mm.transform_format = MultiMesh.TRANSFORM_3D
    mm.mesh = mesh
    mm.instance_count = xforms.size()
    for i in range(xforms.size()):
        mm.set_instance_transform(i, xforms[i])
    var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
    node.multimesh = mm
    parent.add_child(node)


func _build_roads(root: Node3D) -> void:
    var asphalt: StandardMaterial3D = _mat(Color(0.13, 0.13, 0.14))
    var length: float = 480.0 + ROAD_WIDTH
    for c: float in ROADS:
        _box(root, Vector3(c, GROUND_Y - 0.01, 0.0), Vector3(ROAD_WIDTH, 0.1, length), asphalt)
        _box(root, Vector3(0.0, GROUND_Y - 0.02, c), Vector3(length, 0.1, ROAD_WIDTH), asphalt)
    var along_z: Array[Transform3D] = []
    var along_x: Array[Transform3D] = []
    for c: float in ROADS:
        var t: float = -236.0
        while t < 240.0:
            var near_cross: bool = absf(t - roundf(t / 80.0) * 80.0) < 10.0
            if not near_cross:
                along_z.append(Transform3D(Basis(), Vector3(c, GROUND_Y + 0.05, t)))
                along_x.append(Transform3D(Basis(), Vector3(t, GROUND_Y + 0.045, c)))
            t += 8.0
    var dash_z: BoxMesh = BoxMesh.new()
    dash_z.size = Vector3(0.25, 0.02, 4.0)
    dash_z.material = _mat(Color(0.95, 0.95, 0.95))
    var dash_x: BoxMesh = BoxMesh.new()
    dash_x.size = Vector3(4.0, 0.02, 0.25)
    dash_x.material = _mat(Color(0.95, 0.95, 0.95))
    _multimesh(root, dash_z, along_z)
    _multimesh(root, dash_x, along_x)
    var walk: StandardMaterial3D = _mat(Color(0.62, 0.61, 0.58))
    for s: float in [-1.0, 1.0]:
        _box(root, Vector3(s * 248.5, GROUND_Y + 0.03, 0.0), Vector3(3.0, 0.1, 500.0), walk)
        _box(root, Vector3(0.0, GROUND_Y + 0.03, s * 248.5), Vector3(494.0, 0.1, 3.0), walk)


func _build_blocks(root: Node3D, rng: RandomNumberGenerator, slots: Array, sidewalks: Array) -> void:
    var styles: Array[String] = ["glass", "concrete", "brick", "sand", "slate"]
    var facades: Array[Color] = [Color(0.25, 0.42, 0.55), Color(0.68, 0.68, 0.66), Color(0.60, 0.30, 0.22), Color(0.78, 0.66, 0.46), Color(0.28, 0.30, 0.36)]
    var shader: Shader = Shader.new()
    shader.code = WINDOW_SHADER
    var window_mats: Array[ShaderMaterial] = []
    for color: Color in facades:
        var sm: ShaderMaterial = ShaderMaterial.new()
        sm.shader = shader
        sm.set_shader_parameter("facade", color)
        sm.set_shader_parameter("glass", Color(0.08, 0.12, 0.18))
        window_mats.append(sm)

    var walk: StandardMaterial3D = _mat(Color(0.62, 0.61, 0.58))
    var billboard_count: int = 0
    for bx in range(6):
        for bz in range(6):
            var cx: float = -200.0 + bx * 80.0
            var cz: float = -200.0 + bz * 80.0
            _box(root, Vector3(cx, GROUND_Y + 0.02, cz), Vector3(66.0, 0.12, 66.0), walk)
            _add_sidewalk_loop(sidewalks, cx, cz)
            if Vector2(cx, cz).is_equal_approx(PARK_CENTER):
                _build_park(root, cx, cz)
                continue
            for ox: float in [-15.0, 15.0]:
                for oz: float in [-15.0, 15.0]:
                    var center_bonus: float = clampf(1.0 - Vector2(cx, cz).length() / 290.0, 0.0, 1.0)
                    var height: float = clampf(rng.randf_range(12.0, 34.0) + center_bonus * rng.randf_range(5.0, 36.0), 12.0, 65.0)
                    var size: Vector3 = Vector3(rng.randf_range(20.0, 26.0), height, rng.randf_range(20.0, 26.0))
                    var idx: int = rng.randi_range(0, styles.size() - 1)
                    var base: Vector3 = Vector3(cx + ox, GROUND_Y, cz + oz)
                    var body: StaticBody3D = _solid(root, base + Vector3(0.0, height * 0.5, 0.0), size, window_mats[idx])
                    body.name = "Building_%d" % slots.size()
                    body.set_meta("slot_id", slots.size())
                    body.set_meta("style", styles[idx])
                    body.add_to_group("city_building")
                    if slots.size() % 33 == 5 and billboard_count < 4:
                        _add_billboard(body, size, billboard_count)
                        billboard_count += 1
                    slots.append({"id": slots.size(), "pos": base, "size": size, "style": styles[idx], "yaw": 0.0, "node": body})


func _add_sidewalk_loop(sidewalks: Array, cx: float, cz: float) -> void:
    var y: float = GROUND_Y + 0.1
    var r: float = 31.5
    var corners: Array[Vector3] = [Vector3(cx - r, y, cz - r), Vector3(cx + r, y, cz - r), Vector3(cx + r, y, cz + r), Vector3(cx - r, y, cz + r)]
    for i in range(4):
        sidewalks.append(PackedVector3Array([corners[i], corners[(i + 1) % 4]]))


func _build_park(root: Node3D, cx: float, cz: float) -> void:
    var y: float = GROUND_Y
    _box(root, Vector3(cx, y + 0.07, cz), Vector3(56.0, 0.08, 56.0), _mat(Color(0.25, 0.52, 0.22)))
    var stone: StandardMaterial3D = _mat(Color(0.85, 0.83, 0.76))
    _solid(root, Vector3(cx, y + 1.0, cz), Vector3(8.0, 2.0, 8.0), stone)
    _solid(root, Vector3(cx, y + 14.0, cz), Vector3(2.4, 24.0, 2.4), stone)
    _box(root, Vector3(cx, y + 27.0, cz), Vector3(3.2, 2.0, 3.2), _mat(Color(1.0, 0.75, 0.2), 0.8))
    var leaf: SphereMesh = SphereMesh.new()
    leaf.radius = 3.0
    leaf.height = 6.0
    leaf.radial_segments = 8
    leaf.rings = 4
    leaf.material = _mat(Color(0.18, 0.45, 0.18))
    for ox: float in [-22.0, 22.0]:
        for oz: float in [-22.0, 0.0, 22.0]:
            _solid(root, Vector3(cx + ox, y + 2.0, cz + oz), Vector3(0.7, 4.0, 0.7), _mat(Color(0.35, 0.22, 0.12)))
            var mi: MeshInstance3D = MeshInstance3D.new()
            mi.mesh = leaf
            mi.position = Vector3(cx + ox, y + 6.0, cz + oz)
            root.add_child(mi)


func _add_billboard(body: StaticBody3D, size: Vector3, index: int) -> void:
    var texts: Array[String] = ["SKY DRONE", "KOPI NUSANTARA", "TERBANG AMAN", "DRONE CITY"]
    var top: float = size.y * 0.5
    _box(body, Vector3(0.0, top + 4.0, 0.0), Vector3(16.0, 6.0, 0.4), _mat(Color(0.05, 0.25, 0.55), 0.4))
    for ox: float in [-6.0, 6.0]:
        _box(body, Vector3(ox, top + 0.5, 0.0), Vector3(0.4, 1.0, 0.4), _mat(Color(0.2, 0.2, 0.2)))
    for side: float in [1.0, -1.0]:
        var label: Label3D = Label3D.new()
        label.text = texts[index]
        label.font_size = 96
        label.pixel_size = 0.018
        label.position = Vector3(0.0, top + 4.0, 0.25 * side)
        label.rotation.y = 0.0 if side > 0.0 else PI
        body.add_child(label)


func _build_lamps(root: Node3D) -> void:
    var poles: Array[Transform3D] = []
    var heads: Array[Transform3D] = []
    for road: float in ROADS:
        for block in range(6):
            var center: float = -200.0 + block * 80.0
            for off: float in [-20.0, 20.0]:
                for side: float in [-8.2, 8.2]:
                    if absf(road + side) > 248.0:
                        continue
                    for p: Vector2 in [Vector2(road + side, center + off), Vector2(center + off, road + side)]:
                        poles.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 3.0, p.y)))
                        heads.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 6.1, p.y)))
    var pole: BoxMesh = BoxMesh.new()
    pole.size = Vector3(0.2, 6.0, 0.2)
    pole.material = _mat(Color(0.2, 0.21, 0.23))
    var head: BoxMesh = BoxMesh.new()
    head.size = Vector3(0.7, 0.3, 0.7)
    head.material = _mat(Color(1.0, 0.9, 0.6), 1.2)
    _multimesh(root, pole, poles)
    _multimesh(root, head, heads)
