class_name RuralHousingBuilder
extends RefCounted
## Rumah desa & suburb ringan (L, U, tingkat, villa, desa). Statis, non-destructible.

const FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
const CHUNK: float = 180.0
const HASH_CELL: float = 24.0
const VIS_RANGE: float = 185.0
const GROUND_Y: float = 2.0
const TYPES: Array[String] = ["house_l", "house_u", "house_2story", "house_luxury", "house_village"]
const HEIGHT_METHODS: Array[String] = ["get_height", "height_at", "get_height_at", "get_terrain_height", "sample_height"]
const QUOTA: Array[int] = [80, 28, 40, 30, 30, 16, 16]
const MIN_HOUSES: int = 200
const VILLAGES: Array[Rect2] = [
    Rect2(-300, -720, 600, 160), Rect2(-380, 500, 800, 400), Rect2(-760, -320, 260, 500),
    Rect2(450, -380, 270, 560), Rect2(320, -600, 180, 120), Rect2(180, 620, 260, 200),
]
const WALLS: Array[Color] = [
    Color(0.91, 0.84, 0.68), Color(0.72, 0.42, 0.30), Color(0.74, 0.80, 0.70),
    Color(0.93, 0.92, 0.88), Color(0.60, 0.44, 0.28),
]
const ROOFS: Array[Color] = [Color(0.68, 0.29, 0.17), Color(0.40, 0.25, 0.17), Color(0.27, 0.31, 0.36)]
const BASE_COL: Color = Color(0.45, 0.43, 0.40)
const TILE_COL: Color = Color(0.74, 0.62, 0.48)
const WHITE_COL: Color = Color(0.95, 0.94, 0.90)
const GLASS_COL: Color = Color(0.22, 0.36, 0.48)
const WOOD_COL: Color = Color(0.35, 0.21, 0.12)
const BAMBOO_COL: Color = Color(0.68, 0.60, 0.32)

var _terrain: Object = null
var _height_method: String = ""
var _flags: GDScript = null
var _flag_methods: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _cache: Dictionary = {}
var _house_hash: Dictionary = {}
var _lane_hash: Dictionary = {}


func build(world_seed: int, terrain: Object) -> Node3D:
    var root: Node3D = Node3D.new()
    root.name = "RuralHousing"
    _terrain = terrain
    _rng.seed = world_seed + 6006
    _cache.clear()
    _house_hash.clear()
    _lane_hash.clear()
    _load_flags()
    if _flags != null:
        var enabled: Variant = _flags.get_script_constant_map().get("ENABLE_RURAL_HOUSING", true)
        if not bool(enabled):
            return root
    _find_height_method()

    var cands: Array[Dictionary] = []
    var lanes: Array[Dictionary] = []
    var anchors: Array[Vector2] = []
    _collect_highways(cands, anchors)
    _collect_lanes(lanes, anchors)
    for lane: Dictionary in lanes:
        _register_lane(lane, cands)
    _shuffle(cands)

    var mesh_chunks: Dictionary = {}
    var bodies: Dictionary = {}
    var counts: Array[int] = [0, 0, 0, 0, 0, 0, 0]
    var total: int = 0
    for c: Dictionary in cands:
        var area: int = c["area"]
        if counts[area] < QUOTA[area] and _try_place(root, c, mesh_chunks, bodies):
            counts[area] += 1
            total += 1
    # Isi ulang bila kuota suatu area tidak tercapai karena clearance.
    for c: Dictionary in cands:
        if total >= MIN_HOUSES:
            break
        if _try_place(root, c, mesh_chunks, bodies):
            total += 1

    var paving: Dictionary = {}
    for lane: Dictionary in lanes:
        _pave(lane, paving)
    var mat: StandardMaterial3D = StandardMaterial3D.new()
    mat.vertex_color_use_as_albedo = true
    mat.vertex_color_is_srgb = true
    mat.roughness = 0.95
    _emit(root, mesh_chunks, mat, "Houses")
    _emit(root, paving, mat, "Lanes")
    root.set_meta("house_count", total)
    return root


# ---------- Modul opsional & terrain ----------
func _load_flags() -> void:
    _flags = null
    _flag_methods.clear()
    if not ResourceLoader.exists(FLAGS_PATH):
        return
    var script: Resource = load(FLAGS_PATH)
    if script is GDScript and (script as GDScript).can_instantiate():
        _flags = script as GDScript
        for m: Dictionary in _flags.get_script_method_list():
            _flag_methods[String(m["name"])] = true


func _find_height_method() -> void:
    _height_method = ""
    if _terrain != null:
        for m: String in HEIGHT_METHODS:
            if _terrain.has_method(m):
                _height_method = m
                return
    push_warning("RuralHousing: method tinggi terrain tidak ditemukan, memakai GROUND_Y.")


func _ground(x: float, z: float) -> float:
    if _height_method.is_empty():
        return GROUND_Y
    var h: Variant = _terrain.call(_height_method, x, z)
    return float(h)


# ---------- Jalan & gang ----------
func _collect_highways(cands: Array[Dictionary], anchors: Array[Vector2]) -> void:
    for road: Dictionary in BiomeLayout.get_highways():
        if String(road["kind"]) == "park_loop":
            continue
        var pts: PackedVector2Array = road["points"]
        var half: float = float(road["width"]) * 0.5
        var carry: float = 0.0
        for i in range(pts.size() - 1):
            var a: Vector2 = pts[i]
            var b: Vector2 = pts[i + 1]
            anchors.append(a)
            var length: float = a.distance_to(b)
            var dir: Vector2 = (b - a).normalized()
            while carry < length:
                var p: Vector2 = a + dir * carry
                if p.length() >= 390.0 and p.length() <= 660.0:
                    for side: float in [-1.0, 1.0]:
                        cands.append({"road": p, "n": dir.orthogonal() * side, "half": half + 12.0, "area": 0})
                carry += 22.0
            carry -= length


func _collect_lanes(lanes: Array[Dictionary], anchors: Array[Vector2]) -> void:
    for v: float in [-325.0, -200.0, -80.0, 80.0, 200.0, 325.0]:
        anchors.append_array([Vector2(v, -332), Vector2(v, 332), Vector2(-332, v), Vector2(332, v)])
    # Jalan lokal suburb: busur pendek bergelombang.
    for ring: float in [440.0, 560.0]:
        for k in range(8):
            var start: float = TAU * float(k) / 8.0 + ring * 0.001
            var arc: PackedVector2Array = PackedVector2Array()
            for i in range(9):
                var ang: float = start + 0.55 * float(i) / 8.0
                var rad: float = ring + sin(float(i) * 1.3 + float(k)) * 8.0
                arc.append(Vector2(cos(ang), sin(ang)) * rad)
            lanes.append({"pts": arc, "half": 2.0, "area": 0, "houses": true})
    for v in range(VILLAGES.size()):
        var r: Rect2 = VILLAGES[v]
        var vertical: bool = r.size.y > r.size.x
        var long_len: float = maxf(r.size.x, r.size.y)
        var short_len: float = minf(r.size.x, r.size.y)
        var count: int = maxi(1, int(short_len / 75.0))
        for i in range(count):
            var off: float = (float(i) + 0.5) * short_len / float(count)
            var pts: PackedVector2Array = PackedVector2Array()
            var steps: int = ceili(long_len / 30.0)
            for s in range(steps + 1):
                var t: float = long_len * float(s) / float(steps)
                var w: float = off + sin(t * 0.025 + float(i + v) * 1.9) * 9.0
                pts.append(r.position + (Vector2(w, t) if vertical else Vector2(t, w)))
            lanes.append({"pts": pts, "half": 1.8, "area": v + 1, "houses": true})
        var center: Vector2 = r.get_center()
        var axis: Vector2 = Vector2(short_len * 0.5, 0.0) if vertical else Vector2(0.0, short_len * 0.5)
        lanes.append({"pts": PackedVector2Array([center - axis, center, center + axis]), "half": 2.2, "area": v + 1, "houses": false})
        var best: Vector2 = anchors[0]
        for a: Vector2 in anchors:
            if center.distance_squared_to(a) < center.distance_squared_to(best):
                best = a
        lanes.append({"pts": PackedVector2Array([center, center.lerp(best, 0.5) + Vector2(9, -7), best]), "half": 2.2, "area": v + 1, "houses": false})


func _register_lane(lane: Dictionary, cands: Array[Dictionary]) -> void:
    var pts: PackedVector2Array = lane["pts"]
    var half: float = lane["half"]
    var houses: bool = lane["houses"]
    var carry: float = 0.0
    var next_house: float = 8.0
    for i in range(pts.size() - 1):
        var a: Vector2 = pts[i]
        var length: float = a.distance_to(pts[i + 1])
        var dir: Vector2 = (pts[i + 1] - a).normalized()
        while carry < length:
            var p: Vector2 = a + dir * carry
            var key: Vector2i = _key(p, HASH_CELL)
            if not _lane_hash.has(key):
                _lane_hash[key] = []
            _lane_hash[key].append(p)
            next_house -= 4.0
            if houses and next_house <= 0.0:
                next_house = 22.0
                for side: float in [-1.0, 1.0]:
                    cands.append({"road": p, "n": dir.orthogonal() * side, "half": half, "area": lane["area"]})
            carry += 4.0
        carry -= length


# ---------- Clearance ----------
func _blocked(p: Vector2, city_limit: float, rice_pad: float) -> bool:
    var x: float = p.x
    var z: float = p.y
    if (absf(x) < city_limit and absf(z) < city_limit) or z > 1190.0 or absf(x) > 1750.0:
        return true
    if p.distance_to(BiomeLayout.LAKE_CENTER) < BiomeLayout.LAKE_RADIUS + 30.0:
        return true
    if BiomeLayout.MILITARY_RECT.grow(25.0).has_point(p) or BiomeLayout.DESERT_RECT.grow(15.0).has_point(p):
        return true
    if p.distance_to(Vector2(-1280, -1200)) < 350.0:
        return true
    if z >= 700.0 and absf(x - (-816.0 + 40.0 * sin((z - 544.0) / 110.0))) < 34.0:
        return true
    if _stream_distance(p) < 22.0:
        return true
    return _in_rice(p, rice_pad) or _near_worship(p, 28.0) or _near_hollow(p, 26.0)


func _stream_distance(p: Vector2) -> float:
    if _flag_methods.has("distance_to_waterfall_stream"):
        var d: Variant = _flags.call("distance_to_waterfall_stream", p.x, p.y)
        return float(d)
    var pts: PackedVector2Array = PackedVector2Array([
        Vector2(-1065, -975), Vector2(-1140, -760), Vector2(-1170, -480), Vector2(-1120, -180),
        Vector2(-1030, 80), Vector2(-940, 290), Vector2(-880, 400),
    ])
    var best: float = INF
    for i in range(pts.size() - 1):
        best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])))
    return best


func _in_rice(p: Vector2, pad: float) -> bool:
    if _flag_methods.has("is_in_rice_field"):
        var hit: Variant = _flags.call("is_in_rice_field", p.x, p.y, pad)
        return bool(hit)
    # [x, z, kolom, baris, yaw]
    var fields: Array = [
        [-360, -640, 4, 4, 0.12], [180, -680, 3, 4, -0.08], [430, -660, 2, 4, 0.25], [560, -120, 4, 4, 0.05],
        [680, 60, 2, 2, -0.15], [-240, 820, 4, 4, 0.08], [220, 920, 3, 4, -0.10], [-40, 1020, 2, 4, 0.04],
        [-720, -160, 3, 4, 0.18], [-600, 100, 2, 2, -0.12],
    ]
    for f: Array in fields:
        var local: Vector2 = (p - Vector2(float(f[0]), float(f[1]))).rotated(float(f[4]))
        if absf(local.x) < float(f[2]) * 6.0 + pad and absf(local.y) < float(f[3]) * 6.0 + pad:
            return true
    return false


func _near_worship(p: Vector2, radius: float) -> bool:
    if _flag_methods.has("is_near_worship"):
        var hit: Variant = _flags.call("is_near_worship", p.x, p.y, radius)
        return bool(hit)
    for s: Vector2 in [Vector2(-200, -200), Vector2(120, 640), Vector2(200, -200), Vector2(-620, -80), Vector2(-200, 200),
            Vector2(460, -340), Vector2(200, 200), Vector2(-180, -560), Vector2(40, -280), Vector2(360, 680)]:
        if p.distance_to(s) < radius:
            return true
    return false


func _near_hollow(p: Vector2, radius: float) -> bool:
    if _flag_methods.has("is_near_hollow_building"):
        var hit: Variant = _flags.call("is_near_hollow_building", p.x, p.y, radius)
        return bool(hit)
    for s: Vector2 in [Vector2(-40, -120), Vector2(120, 40), Vector2(-40, 120)]:
        if p.distance_to(s) < radius:
            return true
    return false


func _on_road(p: Vector2) -> bool:
    var info: Dictionary = BiomeLayout.get_road_info(p.x, p.y)
    var factor: Variant = info.get("factor", 0.0)
    return float(factor) > 0.12


# ---------- Penempatan ----------
func _pick_type(area: int) -> int:
    var roll: float = _rng.randf()
    var limits: Array = [0.22, 0.40, 0.66, 0.80] if area == 0 else [0.18, 0.28, 0.36, 0.40]
    for i in range(limits.size()):
        if roll < float(limits[i]):
            return i
    return 4


func _try_place(root: Node3D, c: Dictionary, mesh_chunks: Dictionary, bodies: Dictionary) -> bool:
    var area: int = c["area"]
    var road: Vector2 = c["road"]
    var n: Vector2 = c["n"]
    var half: float = c["half"]
    var type: int = _pick_type(area)
    var variant: int = _rng.randi_range(0, 2)
    var data: Dictionary = _variant(type, variant)
    var s: float = _rng.randf_range(0.85, 1.20)
    var base_radius: float = data["radius"]
    var radius: float = clampf(base_radius * s, 9.0, 14.0)
    var p: Vector2 = road + n * (half + radius * 0.75 + _rng.randf_range(0.5, 4.0))

    if _blocked(p, 338.0, 10.0) or _on_road(p):
        return false
    for o: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
        if _on_road(p + o * radius * 0.7):
            return false
    var key: Vector2i = _key(p, HASH_CELL)
    for dx in range(-2, 3):
        for dz in range(-2, 3):
            var cell: Vector2i = key + Vector2i(dx, dz)
            for h: Vector3 in _house_hash.get(cell, []):
                if p.distance_to(Vector2(h.x, h.y)) < radius + h.z:
                    return false
            for q: Vector2 in _lane_hash.get(cell, []):
                if p.distance_to(q) < radius * 0.65 + 1.5:
                    return false

    var front: Vector2 = -n
    var yaw: float = atan2(front.x, front.y) + _rng.randf_range(-0.07, 0.07)
    var turn: Basis = Basis(Vector3.UP, yaw)
    var high: float = _ground(p.x, p.y)
    var low: float = high
    for o: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
        var corner: Vector3 = turn * Vector3(o.x, 0.0, o.y) * radius * 0.65
        var h: float = _ground(p.x + corner.x, p.y + corner.z)
        high = maxf(high, h)
        low = minf(low, h)
    if low < 0.8 or high - low > 2.2:
        return false

    if not _house_hash.has(key):
        _house_hash[key] = []
    _house_hash[key].append(Vector3(p.x, p.y, radius))

    var origin: Vector3 = Vector3(p.x, high, p.y)
    var ck: Vector2i = _key(p, CHUNK)
    var st: SurfaceTool = _chunk_tool(mesh_chunks, ck)
    var mesh: ArrayMesh = data["mesh"]
    st.append_from(mesh, 0, Transform3D(turn.scaled(Vector3.ONE * s), origin - _chunk_center(ck)))

    if not bodies.has(ck):
        var body: StaticBody3D = StaticBody3D.new()
        body.collision_layer = 1
        body.collision_mask = 0
        body.position = _chunk_center(ck)
        root.add_child(body)
        bodies[ck] = body
    var target: StaticBody3D = bodies[ck]
    var boxes: Array = data["boxes"]
    for b: Array in boxes:
        var center: Vector3 = b[0]
        var size: Vector3 = b[1]
        var shape: BoxShape3D = BoxShape3D.new()
        shape.size = size * s
        var col: CollisionShape3D = CollisionShape3D.new()
        col.shape = shape
        col.transform = Transform3D(turn, origin - target.position + turn * (center * s))
        target.add_child(col)
    return true


# ---------- Gang: paving mengikuti tinggi tanah ----------
func _pave(lane: Dictionary, chunks: Dictionary) -> void:
    var pts: PackedVector2Array = lane["pts"]
    var half: float = lane["half"]
    var color: Color = Color(0.52, 0.48, 0.43) if half > 2.0 else Color(0.56, 0.43, 0.29)
    for i in range(pts.size() - 1):
        var steps: int = maxi(1, ceili(pts[i].distance_to(pts[i + 1]) / 6.0))
        var side: Vector2 = (pts[i + 1] - pts[i]).normalized().orthogonal() * half
        for s in range(steps):
            var a: Vector2 = pts[i].lerp(pts[i + 1], float(s) / float(steps))
            var b: Vector2 = pts[i].lerp(pts[i + 1], float(s + 1) / float(steps))
            var mid: Vector2 = (a + b) * 0.5
            if _blocked(mid, 330.0, 1.0) or _on_road(mid):
                continue
            var ck: Vector2i = _key(mid, CHUNK)
            var st: SurfaceTool = _chunk_tool(chunks, ck)
            var v: Array[Vector3] = []
            for q: Vector2 in [a - side, a + side, b + side, b - side]:
                v.append(Vector3(q.x, _ground(q.x, q.y) + 0.08, q.y) - _chunk_center(ck))
            _quad(st, v[0], v[1], v[2], v[3], color, Vector3.UP)


func _emit(root: Node3D, chunks: Dictionary, mat: Material, prefix: String) -> void:
    for ck: Vector2i in chunks:
        var st: SurfaceTool = chunks[ck]
        st.set_material(mat)
        var mi: MeshInstance3D = MeshInstance3D.new()
        mi.name = "%s_%d_%d" % [prefix, ck.x, ck.y]
        mi.mesh = st.commit()
        mi.position = _chunk_center(ck)
        mi.visibility_range_end = VIS_RANGE
        mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        root.add_child(mi)


# ---------- Model rumah (depan = +Z) ----------
func _variant(type: int, variant: int) -> Dictionary:
    var key: String = "%s_%d" % [TYPES[type], variant]
    if _cache.has(key):
        return _cache[key]
    var wall: Color = WALLS[(type + variant * 2) % WALLS.size()]
    var roof: Color = ROOFS[(type + variant) % ROOFS.size()]
    var st: SurfaceTool = SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var boxes: Array = []
    var radius: float = 9.0
    match type:
        0:
            _wing(st, boxes, 0.0, -2.5, 11.0, 5.0, 3.2, wall)
            _wing(st, boxes, -3.0, 2.0, 5.0, 4.0, 3.2, wall)
            _gable(st, Vector3(0, 3.2, -2.5), 11.8, 5.8, 2.0, true, roof, wall)
            _gable(st, Vector3(-3, 3.2, 1.0), 5.8, 6.8, 1.8, false, roof, wall)
            _box(st, Vector3(2.5, 0.1, 2.0), Vector3(6.0, 0.2, 4.0), TILE_COL)
            _box(st, Vector3(2.5, 2.8, 2.0), Vector3(6.4, 0.18, 4.4), roof)
            _box(st, Vector3(5.3, 1.4, 3.7), Vector3(0.2, 2.8, 0.2), WHITE_COL)
            _door(st, 1.2, 0.0)
            _window(st, Vector3(4.0, 1.7, 0.0))
            _window(st, Vector3(-3.0, 1.7, 4.0))
        1:
            _wing(st, boxes, 0.0, -4.0, 13.0, 5.0, 3.2, wall)
            _gable(st, Vector3(0, 3.2, -4.0), 13.8, 5.8, 2.1, true, roof, wall)
            for x: float in [-4.25, 4.25]:
                _wing(st, boxes, x, 1.5, 4.5, 6.0, 3.0, wall)
                _gable(st, Vector3(x, 3.0, 0.8), 5.2, 8.0, 1.7, false, roof, wall)
                _window(st, Vector3(x, 1.6, 4.5))
            _box(st, Vector3(0, 0.08, 1.5), Vector3(4.0, 0.16, 6.0), TILE_COL)
            _door(st, 0.0, -1.5)
        2:
            _wing(st, boxes, 0.0, 0.0, 9.0, 7.0, 3.1, wall)
            _box(st, Vector3(0, 4.55, -0.8), Vector3(8.0, 2.9, 5.4), wall)
            boxes.append([Vector3(0, 5.0, -0.8), Vector3(8.0, 3.8, 5.4)])
            _hip(st, Vector3(0, 6.0, -0.8), 9.0, 6.4, 1.8, roof)
            _box(st, Vector3(0, 3.18, 0.0), Vector3(9.4, 0.16, 7.4), WHITE_COL)
            _box(st, Vector3(0, 4.2, 3.4), Vector3(9.0, 0.1, 0.1), WOOD_COL)
            for i in range(7):
                _box(st, Vector3(-4.4 + float(i) * 1.466, 3.7, 3.4), Vector3(0.08, 1.0, 0.08), WOOD_COL)
            _box(st, Vector3(2.2, 2.8, 5.0), Vector3(4.6, 0.15, 3.2), roof)
            _box(st, Vector3(4.3, 1.4, 6.4), Vector3(0.18, 2.8, 0.18), WHITE_COL)
            _door(st, -1.8, 3.5)
            _window(st, Vector3(1.8, 1.7, 3.5))
            _window(st, Vector3(-2.0, 4.6, 1.9))
            _window(st, Vector3(2.0, 4.6, 1.9))
        3:
            radius = 11.5
            _wing(st, boxes, 0.0, -2.0, 13.0, 8.0, 3.4, wall)
            _box(st, Vector3(1.5, 4.9, -2.8), Vector3(8.0, 3.0, 6.0), wall)
            boxes.append([Vector3(1.5, 5.4, -2.8), Vector3(8.0, 4.0, 6.0)])
            _hip(st, Vector3(0, 3.4, -2.0), 14.2, 9.2, 1.5, roof)
            _hip(st, Vector3(1.5, 6.4, -2.8), 9.2, 7.2, 2.0, roof.darkened(0.15))
            _box(st, Vector3(1.0, 3.05, 3.4), Vector3(7.0, 0.3, 3.0), WHITE_COL)
            for x: float in [-2.2, 0.2, 2.4, 4.2]:
                _box(st, Vector3(x, 1.5, 4.6), Vector3(0.35, 3.0, 0.35), WHITE_COL)
            for x: float in [-5.0, 5.0]:
                _box(st, Vector3(x, -0.8, 7.5), Vector3(5.0, 3.4, 0.3), WHITE_COL)
                boxes.append([Vector3(x, 0.45, 7.5), Vector3(5.0, 0.9, 0.3)])
            _box(st, Vector3(-4.8, -1.2, 4.6), Vector3(4.4, 2.6, 3.4), WHITE_COL)
            _box(st, Vector3(-4.8, 0.14, 4.6), Vector3(3.8, 0.06, 2.8), Color(0.18, 0.62, 0.82))
            _box(st, Vector3(5.8, -0.9, 4.8), Vector3(2.4, 2.3, 3.0), Color(0.24, 0.48, 0.20))
            _door(st, 1.2, 2.0)
            _window(st, Vector3(-3.5, 1.8, 2.0))
            _window(st, Vector3(4.6, 1.8, 2.0))
            _window(st, Vector3(1.5, 5.0, 0.2))
        _:
            _wing(st, boxes, 0.0, -1.0, 7.6, 6.0, 2.9, wall)
            _gable(st, Vector3(0, 2.9, -1.0), 8.6, 7.0, 2.2, true, roof, wall)
            _box(st, Vector3(0, 0.1, 3.0), Vector3(7.6, 0.2, 2.0), TILE_COL)
            _box(st, Vector3(0, 2.55, 3.1), Vector3(8.0, 0.15, 2.4), roof.darkened(0.1))
            for x: float in [-3.6, 3.6]:
                _box(st, Vector3(x, 1.27, 4.0), Vector3(0.16, 2.55, 0.16), WOOD_COL)
            _door(st, 0.0, 2.0)
            _window(st, Vector3(-2.4, 1.6, 2.0))
            _window(st, Vector3(2.4, 1.6, 2.0))
            if variant == 1:
                for i in range(12):
                    var fx: float = -4.4 + float(i) * 0.8
                    if absf(fx) > 1.0:
                        _box(st, Vector3(fx, 0.35, 5.4), Vector3(0.12, 0.9, 0.12), BAMBOO_COL)
                for x: float in [-2.8, 2.8]:
                    _box(st, Vector3(x, 0.55, 5.4), Vector3(3.3, 0.1, 0.08), BAMBOO_COL)
    _yard_props(st, type, variant)
    var data: Dictionary = {"mesh": st.commit(), "boxes": boxes, "radius": radius}
    _cache[key] = data
    return data


# Prop halaman menyatu dengan mesh rumah (tanpa draw call tambahan).
func _yard_props(st: SurfaceTool, type: int, variant: int) -> void:
    var clay: Color = Color(0.72, 0.36, 0.20)
    var leaf: Color = Color(0.18, 0.48, 0.20)
    var front: float = 6.2 if type == 2 or type == 3 else 4.8
    for i in range(2 + variant):
        var x: float = -3.4 + float(i) * 0.9
        _box(st, Vector3(x, 0.22, front), Vector3(0.42, 0.44, 0.42), clay)
        _box(st, Vector3(x, 0.68, front), Vector3(0.6, 0.5, 0.6), leaf.lightened(0.08 * float(i % 2)))
    if variant != 2:
        return
    var iron: Color = Color(0.26, 0.27, 0.29)
    for x: float in [4.9, 6.1]:
        for z: float in [-4.6, -3.4]:
            _box(st, Vector3(x, 1.0, z), Vector3(0.14, 4.6, 0.14), iron)
    _box(st, Vector3(5.5, 3.35, -4.0), Vector3(1.6, 0.12, 1.6), iron)
    _box(st, Vector3(5.5, 4.2, -4.0), Vector3(1.4, 1.6, 1.4), Color(0.92, 0.44, 0.08))


# Badan rumah + pondasi turun 2.5 m + collider.
func _wing(st: SurfaceTool, boxes: Array, x: float, z: float, w: float, d: float, h: float, wall: Color) -> void:
    _box(st, Vector3(x, -1.175, z), Vector3(w + 0.3, 2.65, d + 0.3), BASE_COL)
    _box(st, Vector3(x, h * 0.5, z), Vector3(w, h, d), wall)
    boxes.append([Vector3(x, (h + 0.8 - 2.5) * 0.5, z), Vector3(w, h + 0.8 + 2.5, d)])


func _door(st: SurfaceTool, x: float, face_z: float) -> void:
    _box(st, Vector3(x, 1.15, face_z + 0.05), Vector3(1.2, 2.3, 0.1), WOOD_COL)


func _window(st: SurfaceTool, pos: Vector3) -> void:
    _box(st, pos + Vector3(0, 0, 0.03), Vector3(1.7, 1.3, 0.06), WHITE_COL)
    _box(st, pos + Vector3(0, 0, 0.08), Vector3(1.45, 1.05, 0.06), GLASS_COL)


# ---------- Primitif ----------
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, color: Color, out: Vector3) -> void:
    var n: Vector3 = (c - a).cross(b - a).normalized()
    var second: Vector3 = b
    var third: Vector3 = c
    if n.dot(out) < 0.0:
        n = -n
        second = c
        third = b
    for v: Vector3 in [a, second, third]:
        # Fake AO: makin dekat tanah makin gelap.
        st.set_color(color.darkened(0.32 * (1.0 - smoothstep(0.0, 1.5, v.y))))
        st.set_normal(n)
        st.add_vertex(v)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, out: Vector3) -> void:
    _tri(st, a, b, c, color, out)
    _tri(st, a, c, d, color, out)


func _box(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
    var h: Vector3 = size * 0.5
    for axis in range(3):
        for sign_v: float in [-1.0, 1.0]:
            var n: Vector3 = Vector3.ZERO
            n[axis] = sign_v
            var u: Vector3 = Vector3.ZERO
            u[(axis + 1) % 3] = h[(axis + 1) % 3]
            var v: Vector3 = Vector3.ZERO
            v[(axis + 2) % 3] = h[(axis + 2) % 3]
            var f: Vector3 = center + n * h[axis]
            _quad(st, f - u - v, f + u - v, f + u + v, f - u + v, color, n)


func _gable(st: SurfaceTool, base: Vector3, w: float, d: float, h: float, along_x: bool, roof: Color, wall: Color) -> void:
    var r: Vector3 = Vector3(w * 0.5, 0, 0) if along_x else Vector3(0, 0, d * 0.5)
    var s: Vector3 = Vector3(0, 0, d * 0.5) if along_x else Vector3(w * 0.5, 0, 0)
    var top: Vector3 = base + Vector3(0, h, 0)
    for k: float in [-1.0, 1.0]:
        _quad(st, base - r + s * k, base + r + s * k, top + r, top - r, roof, s.normalized() * k + Vector3.UP)
        _tri(st, base + r * k - s, base + r * k + s, top + r * k, wall, r.normalized() * k)


func _hip(st: SurfaceTool, base: Vector3, w: float, d: float, h: float, roof: Color) -> void:
    var hw: float = w * 0.5
    var hd: float = d * 0.5
    var ridge: float = maxf(hw - hd, 0.0)
    var t0: Vector3 = base + Vector3(-ridge, h, 0)
    var t1: Vector3 = base + Vector3(ridge, h, 0)
    var a: Vector3 = base + Vector3(-hw, 0, -hd)
    var b: Vector3 = base + Vector3(hw, 0, -hd)
    var c: Vector3 = base + Vector3(hw, 0, hd)
    var e: Vector3 = base + Vector3(-hw, 0, hd)
    _quad(st, e, c, t1, t0, roof, Vector3(0, 1, 1))
    _quad(st, a, b, t1, t0, roof, Vector3(0, 1, -1))
    _tri(st, b, c, t1, roof, Vector3(1, 1, 0))
    _tri(st, a, e, t0, roof, Vector3(-1, 1, 0))


# ---------- Util ----------
func _key(p: Vector2, cell: float) -> Vector2i:
    return Vector2i(floori(p.x / cell), floori(p.y / cell))


func _chunk_center(ck: Vector2i) -> Vector3:
    return Vector3((float(ck.x) + 0.5) * CHUNK, 0.0, (float(ck.y) + 0.5) * CHUNK)


func _chunk_tool(chunks: Dictionary, ck: Vector2i) -> SurfaceTool:
    if not chunks.has(ck):
        var st: SurfaceTool = SurfaceTool.new()
        st.begin(Mesh.PRIMITIVE_TRIANGLES)
        chunks[ck] = st
    return chunks[ck]


func _shuffle(items: Array[Dictionary]) -> void:
    for i in range(items.size() - 1, 0, -1):
        var j: int = _rng.randi_range(0, i)
        var tmp: Dictionary = items[i]
        items[i] = items[j]
        items[j] = tmp
