class_name MinimapWidget
extends Control

const WORLD_HALF := 800.0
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

const REDRAW_INTERVAL := 1.0 / 14.0


func _init() -> void:
    custom_minimum_size = Vector2(170, 170)
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    clip_contents = true


static func canonical_zone(zone_name: String) -> String:
    var key := zone_name.to_lower()
    return str(ZONE_ALIASES.get(key, key))


static func classify(node: Node) -> String:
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
    if pos.distance_squared_to(drone_pos) < 0.25 and home.is_equal_approx(home_pos) \
            and forward.distance_squared_to(drone_forward) < 0.001:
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
    if _dirty and _redraw_wait <= 0.0:
        _dirty = false
        _redraw_wait = REDRAW_INTERVAL
        queue_redraw()


func _map(world: Vector3) -> Vector2:
    var uv := Vector2(world.x, world.z) / (WORLD_HALF * 2.0) + Vector2(0.5, 0.5)
    return uv.clamp(Vector2(0.02, 0.02), Vector2(0.98, 0.98)) * size


func _draw_zones() -> void:
    var half := size * (90.0 / (WORLD_HALF * 2.0))
    var font: Font = ThemeDB.fallback_font
    var drawn := {}
    var used: Array[Rect2] = []
    for key in zones:
        var point: Variant = zones[key]
        if not (point is Vector3):
            continue
        var id := canonical_zone(str(key))
        if drawn.has(id):
            continue
        drawn[id] = true
        var center := _map(point)
        draw_rect(Rect2(center - half, half * 2.0), ZONE_COLORS.get(id, Color.GRAY))
        var text: String = ZONE_LABELS.get(id, id.to_upper())
        var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE).x
        var at := Vector2(
            clampf(center.x - width * 0.5, 2.0, maxf(size.x - width - 2.0, 2.0)),
            clampf(center.y + 3.0, LABEL_SIZE + 1.0, size.y - 18.0))
        var area := Rect2(at - Vector2(0.0, LABEL_SIZE), Vector2(width, LABEL_SIZE + 2.0))
        for other in used:
            if area.intersects(other):
                at.y = other.position.y + other.size.y + LABEL_SIZE
                area.position.y = at.y - LABEL_SIZE
        used.append(area)
        draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, 3, Color.BLACK)
        draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, Color.WHITE)


func _draw() -> void:
    draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.05, 0.03, 0.65))
    _draw_zones()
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
