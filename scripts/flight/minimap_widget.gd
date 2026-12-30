class_name MinimapWidget
extends Control

const WORLD_HALF := 1800.0
const BIOME_PATH := "res://scripts/world/biome_layout.gd"
const BIOME_CELLS := 128
# Cadangan bila konstanta landmark belum ada di BiomeLayout.
const LANDMARKS := [
    ["PIRAMIDA", "PYRAMID_CENTER", Vector2(1150, -1120), Color(1.0, 0.85, 0.35), 3],
    ["CANDI", "CANDI_CENTER", Vector2(-960, -960), Color(0.9, 0.6, 0.45), 4],
    ["OASIS", "OASIS_CENTER", Vector2(700, -700), Color(0.35, 0.95, 0.8), 0],
    ["DANAU", "LAKE_CENTER", Vector2(-816, 544), Color(0.6, 0.85, 1.0), 0],
    ["MILITER", "MILITARY_CENTER", Vector2(816, 578), Color(1.0, 0.45, 0.4), 4],
    ["KOTA", "CITY_CENTER", Vector2(0, 0), Color(0.95, 0.95, 0.95), 0],
    ["CURUG", "", Vector2(-1065, -975), Color(0.35, 0.9, 1.0), 3],
    ["LAUT", "", Vector2(-780, 1450), Color(0.25, 0.55, 0.95), 0],
    ["AIRBASE", "", Vector2(800, 815), Color(0.95, 0.72, 0.25), 3],
]
const COAST_Z := 1250.0
const SEA_COLOR := Color(0.08, 0.28, 0.62)
const MOUNTAIN_CENTER := Vector2(-1280.0, -1200.0)
const MOUNTAIN_MAP_RADIUS := 260.0
const MOUNTAIN_COLOR := Color(0.30, 0.42, 0.32)
const BLAST_SEC := 2.5
const BIOME_COLORS := {
    "city": Color(0.52, 0.52, 0.56),
    "suburb": Color(0.62, 0.55, 0.46),
    "rural": Color(0.55, 0.62, 0.30),
    "forest": Color(0.10, 0.38, 0.17),
    "savanna": Color(0.68, 0.62, 0.30),
    "desert": Color(0.86, 0.68, 0.36),
    "wetland": Color(0.22, 0.45, 0.40),
    "lake": Color(0.18, 0.42, 0.85),
    "military": Color(0.62, 0.34, 0.30),
}
const LABEL_SIZE := 9
const ZONE_COLORS := {
    "city": Color(0.55, 0.55, 0.58, 0.8),
    "lake": Color(0.2, 0.45, 0.9, 0.8),
    "military": Color(0.95, 0.6, 0.55, 0.8),
    "forest": Color(0.2, 0.6, 0.25, 0.8),
    "desert": Color(0.9, 0.7, 0.35, 0.8),
    "kota": Color(0.55, 0.55, 0.58, 0.8),
    "danau": Color(0.2, 0.45, 0.9, 0.8),
    "militer": Color(0.95, 0.6, 0.55, 0.8),
    "hutan": Color(0.2, 0.6, 0.25, 0.8),
    "gurun": Color(0.9, 0.7, 0.35, 0.8),
}
const ZONE_ALIASES := {
    "kota": "city",
    "hutan": "forest",
    "militer": "military",
    "danau": "lake",
    "gurun": "desert",
}
const ZONE_LABELS := {
    "city": "KOTA",
    "forest": "HUTAN",
    "military": "MILITER",
    "lake": "DANAU",
    "desert": "GURUN",
}

var zones := {}
var drone_pos := Vector3.ZERO
var drone_forward := Vector3.FORWARD
var home_pos := Vector3.ZERO
var _tanks := PackedVector3Array()
var _dirty := true
var _redraw_wait := 0.0

const REDRAW_INTERVAL := 0.167

# Peta biome dibakar sekali lalu dipakai ulang sebagai satu tekstur.
static var _biome_texture: ImageTexture = null
static var _biome_tried := false
static var _roads: Array = []
static var _marks: Array = []
# Batas peta mengikuti BiomeLayout.HALF_EXTENT dan COMPACT_SCALE bila ada.
static var _half := WORLD_HALF
static var _scale_k := 1.0
static var _coast_z := COAST_Z

var _blasts: Array[Dictionary] = []


func _init() -> void:
    custom_minimum_size = Vector2(170, 170)
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    clip_contents = true
    texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


func _ready() -> void:
    _bake_biomes()


static func _bake_biomes() -> void:
    if _biome_tried:
        return
    _biome_tried = true
    if not ResourceLoader.exists(BIOME_PATH):
        return
    var layout: Variant = load(BIOME_PATH)
    if not (layout is GDScript):
        return
    var methods := {}
    for info in layout.get_script_method_list():
        methods[info["name"]] = true
    if methods.has("get_highways"):
        _roads = layout.call("get_highways")
    var constants: Dictionary = layout.get_script_constant_map()
    var half: Variant = constants.get("HALF_EXTENT", WORLD_HALF)
    if half is float or half is int:
        _half = maxf(float(half), 100.0)
    var flag_map := {}
    var flags: Variant = constants.get("Flags")
    if flags is GDScript:
        flag_map = flags.get_script_constant_map()
    var compact: Variant = constants.get("COMPACT_SCALE", flag_map.get("COMPACT_SCALE", _half / WORLD_HALF))
    if compact is float or compact is int:
        _scale_k = float(compact)
    var coast: Variant = flag_map.get("COAST_Z", COAST_Z * _scale_k)
    if coast is float or coast is int:
        _coast_z = float(coast)
    _marks.clear()
    for item in LANDMARKS:
        var backup: Vector2 = item[2]
        backup *= _scale_k
        if item[0] == "LAUT":
            backup.y = minf(_coast_z + 200.0 * _scale_k, _half - 50.0)
        var spot: Variant = constants.get(item[1], backup)
        _marks.append([item[0], spot if spot is Vector2 else backup, item[3], item[4]])
    if not methods.has("get_weights"):
        return
    var image := Image.create(BIOME_CELLS, BIOME_CELLS, false, Image.FORMAT_RGBA8)
    var cell := _half * 2.0 / BIOME_CELLS
    for py in BIOME_CELLS:
        for px in BIOME_CELLS:
            var at := Vector2((px + 0.5) * cell - _half, (py + 0.5) * cell - _half)
            var weights: Variant = layout.call("get_weights", at.x, at.y)
            var color := Color(0.25, 0.40, 0.22)
            if weights is Dictionary:
                var total := 0.0
                var mix := Vector3.ZERO
                for key in BIOME_COLORS:
                    var w := maxf(float(weights.get(key, 0.0)), 0.0)
                    var tint: Color = BIOME_COLORS[key]
                    mix += Vector3(tint.r, tint.g, tint.b) * w
                    total += w
                if total > 0.001:
                    mix /= total
                    color = Color(mix.x, mix.y, mix.z)
            if at.y >= _coast_z:
                color = SEA_COLOR
            elif at.distance_to(MOUNTAIN_CENTER * _scale_k) < MOUNTAIN_MAP_RADIUS * _scale_k:
                color = MOUNTAIN_COLOR
            color.a = 0.92
            image.set_pixel(px, py, color)
    _biome_texture = ImageTexture.create_from_image(image)


func add_blast(world_pos: Vector3) -> void:
    if _blasts.size() >= 4:
        _blasts.pop_front()
    _blasts.append({"pos": world_pos, "age": 0.0})
    _dirty = true


static func canonical_zone(zone_name: String) -> String:
    var key := zone_name.to_lower()
    return str(ZONE_ALIASES.get(key, key))


static func classify(node: Node) -> String:
    if node.has_meta("_mm_kind"):
        return node.get_meta("_mm_kind")
    var kind := _classify_raw(node)
    if not kind.is_empty():
        node.set_meta("_mm_kind", kind)
    return kind


static func _classify_raw(node: Node) -> String:
    var text := str(node.name)
    for key in ["entity_type", "target_type", "kind", "type"]:
        if node.has_meta(key):
            text += " " + str(node.get_meta(key))
        var value: Variant = node.get(key)
        if value is String or value is StringName:
            text += " " + str(value)
    for group in node.get_groups():
        text += " " + str(group)
    var script: Variant = node.get_script()
    if script is Script:
        text += " " + script.resource_path.get_file()
    text = text.to_lower()
    if text.contains("tank"):
        return "tank"
    for word in ["building", "gedung"]:
        if text.contains(word):
            return "gedung"
    for word in ["npc", "crowd", "pedestrian"]:
        if text.contains(word):
            return "npc"
    for word in ["aircraft", "fighter", "jet"]:
        if text.contains(word):
            return "aircraft"
    for word in ["watercraft", "boat", "ship", "perahu", "kapal"]:
        if text.contains(word):
            return "boat"
    for word in ["vehicle", "car", "motor", "truck", "kendaraan"]:
        if text.contains(word):
            return "kendaraan"
    return ""


static func is_alive(node: Node) -> bool:
    if node.is_queued_for_deletion():
        return false
    for key in ["destroyed", "is_destroyed", "is_dead"]:
        var flag: Variant = node.get(key)
        if flag is bool and flag:
            return false
    var hp: Variant = node.get("hp")
    if (hp is float or hp is int) and hp <= 0:
        return false
    return true


func set_state(pos: Vector3, forward: Vector3, home: Vector3) -> void:
    # Bandingkan dengan nilai yang terakhir dipakai, agar gerak pelan tetap terakumulasi.
    var turn := Vector2(forward.x, forward.z).angle_to(Vector2(drone_forward.x, drone_forward.z))
    if pos.distance_squared_to(drone_pos) <= 1.0 and home.is_equal_approx(home_pos) \
            and absf(turn) <= 0.052:
        return
    drone_pos = pos
    drone_forward = forward
    home_pos = home
    _dirty = true


func set_tanks(positions: PackedVector3Array) -> void:
    if positions == _tanks:
        return
    _tanks = positions
    _dirty = true


func _process(delta: float) -> void:
    _redraw_wait = maxf(_redraw_wait - delta, 0.0)
    for i in range(_blasts.size() - 1, -1, -1):
        _blasts[i]["age"] += delta
        if _blasts[i]["age"] >= BLAST_SEC:
            _blasts.remove_at(i)
        _dirty = true
    if _dirty and _redraw_wait <= 0.0:
        _dirty = false
        _redraw_wait = REDRAW_INTERVAL
        queue_redraw()


func _map(world: Vector3) -> Vector2:
    var uv := Vector2(world.x, world.z) / (_half * 2.0) + Vector2(0.5, 0.5)
    return uv.clamp(Vector2(0.02, 0.02), Vector2(0.98, 0.98)) * size


func _map_xz(point: Vector2) -> Vector2:
    return _map(Vector3(point.x, 0.0, point.y))


func _draw_roads() -> void:
    for raw_line in _roads:
        var line := PackedVector2Array()
        if raw_line is Dictionary:
            var pts: Variant = raw_line.get("points", PackedVector2Array())
            if pts is PackedVector2Array:
                line = pts
            elif pts is Array:
                for pt: Variant in pts:
                    if pt is Vector2:
                        line.append(pt)
        elif raw_line is PackedVector2Array:
            line = raw_line
        elif raw_line is Array:
            for pt: Variant in raw_line:
                if pt is Vector2:
                    line.append(pt)
        var points := PackedVector2Array()
        for p: Vector2 in line:
            points.append(_map_xz(p))
        if points.size() < 2:
            continue
        draw_polyline(points, Color(0.08, 0.08, 0.08, 0.85), 2.6, true)
        draw_polyline(points, Color(0.88, 0.86, 0.78, 0.95), 1.2, true)


func _draw_marker(at: Vector2, color: Color, sides: int) -> void:
    var dark := Color(0, 0, 0, 0.85)
    if sides < 3:
        draw_circle(at, 3.2, dark)
        draw_circle(at, 2.2, color)
        return
    for pass_data in [[4.6, dark], [3.2, color]]:
        var points := PackedVector2Array()
        for i in sides:
            var angle := TAU * float(i) / float(sides) - PI * 0.5
            points.append(at + Vector2(cos(angle), sin(angle)) * pass_data[0])
        draw_colored_polygon(points, pass_data[1])


func _draw_landmarks() -> void:
    var font: Font = ThemeDB.fallback_font
    var used: Array[Rect2] = []
    for mark in _marks:
        var at := _map_xz(mark[1])
        _draw_marker(at, mark[2], mark[3])
        var text: String = mark[0]
        var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x
        var pos := Vector2(clampf(at.x - width * 0.5, 2.0, maxf(size.x - width - 2.0, 2.0)),
            clampf(at.y + LABEL_SIZE + 4.0, LABEL_SIZE + 1.0, size.y - 18.0))
        var area := Rect2(pos - Vector2(0.0, LABEL_SIZE), Vector2(width, LABEL_SIZE + 2.0))
        for other in used:
            if area.intersects(other):
                pos.y = clampf(at.y - 5.0, LABEL_SIZE + 1.0, size.y - 18.0)
                area.position.y = pos.y - LABEL_SIZE
        used.append(area)
        draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, 4, Color.BLACK)
        draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, Color.WHITE)


func _draw_zones() -> void:
    for key in zones:
        var point: Variant = zones[key]
        if point is Vector3:
            draw_circle(_map(point), 9.0, ZONE_COLORS.get(canonical_zone(str(key)), Color.GRAY))


func _draw() -> void:
    draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.05, 0.03, 0.65))
    if _biome_texture != null:
        draw_texture_rect(_biome_texture, Rect2(Vector2.ZERO, size), false)
    else:
        _draw_zones()
    _draw_roads()
    _draw_landmarks()
    for blast in _blasts:
        var t: float = blast["age"] / BLAST_SEC
        var at := _map(blast["pos"])
        var pulse := fmod(t * 4.0, 1.0)
        draw_circle(at, 4.0 * (1.0 - t) + 1.0, Color(1.0, 0.75, 0.2, 1.0 - t))
        draw_arc(at, 4.0 + pulse * 10.0, 0.0, TAU, 20, Color(1.0, 0.35, 0.1, 1.0 - pulse), 1.5)
    for tank in _tanks:
        draw_circle(_map(tank), 3.0, Color.RED)
    var me := _map(drone_pos)
    var home := _map(home_pos)
    draw_line(me, home, Color(1, 1, 1, 0.35), 1.0)
    draw_circle(home, 4.0, Color.YELLOW)
    var dir := Vector2(drone_forward.x, drone_forward.z)
    dir = dir.normalized() if dir.length() > 0.01 else Vector2.UP
    var side := dir.orthogonal()
    draw_colored_polygon(PackedVector2Array([
        me + dir * 9.0, me - dir * 5.0 + side * 5.0, me - dir * 5.0 - side * 5.0
    ]), Color.WHITE)
    var dist := Vector2(drone_pos.x - home_pos.x, drone_pos.z - home_pos.z).length()
    draw_string(ThemeDB.fallback_font, Vector2(6, size.y - 6), "HOME %dm" % int(dist),
        HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.YELLOW)
    draw_rect(Rect2(Vector2.ZERO, size), Color(0.4, 1.0, 0.6, 0.8), false, 1.5)
