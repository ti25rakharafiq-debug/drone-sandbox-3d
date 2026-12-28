class_name HLODProxyManager
extends Node3D
## HLOD ala GTA: tier DETAIL dan PROXY dibuat sekali, setelah itu hanya toggle visible.
## Hanya node visual yang disentuh; body dan collision tidak pernah diubah.

const CELL: float = 50.0
const NEAR: float = 40.0
const CONE_FAR: float = 135.0
const CONE_DOT: float = 0.48
const PROXY_FAR: float = 245.0
const SIDE_FAR: float = 95.0
const SIDE_DOT: float = -0.35
const DEFAULT_COLOR: Color = Color(0.55, 0.50, 0.45)
const STYLE_COLORS: Dictionary = {
    "glass": Color(0.20, 0.34, 0.46), "concrete": Color(0.52, 0.52, 0.51),
    "brick": Color(0.52, 0.27, 0.21), "sand": Color(0.68, 0.58, 0.42),
    "slate": Color(0.25, 0.27, 0.32),
}

var _chunks: Dictionary = {}
var _timer: float = 0.0
var _last_pos: Vector3 = Vector3.INF
var _last_fwd: Vector3 = Vector3.ZERO
var _headless: bool = DisplayServer.get_name() == "headless"


func _ready() -> void:
    add_to_group("hlod_proxy_manager")


func register_visuals(node: Node, make_proxy: bool) -> void:
    if _headless or node == null:
        return
    if node is GeometryInstance3D:
        _add_visual(node as GeometryInstance3D, make_proxy)
    for child: Node in node.get_children():
        register_visuals(child, make_proxy)


func register_buildings(slots: Array) -> void:
    if _headless:
        return
    for s: Dictionary in slots:
        var size: Vector3 = s["size"]
        var base: Vector3 = s["pos"]
        var yaw: float = s["yaw"]
        var mid: Vector3 = base + Vector3(0.0, size.y * 0.5, 0.0)
        var c: Dictionary = _chunk(mid)
        var turn: Basis = Basis(Vector3.UP, yaw) * Basis.from_scale(size * Vector3(0.98, 1.0, 0.98))
        c["boxes"].append(Transform3D(turn, mid))
        c["colors"].append(STYLE_COLORS.get(s["style"], DEFAULT_COLOR))


func finalize() -> void:
    if _headless:
        return
    var mat: StandardMaterial3D = StandardMaterial3D.new()
    mat.vertex_color_use_as_albedo = true
    mat.vertex_color_is_srgb = true
    mat.roughness = 1.0
    mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
    mat.disable_receive_shadows = true
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
    var box: BoxMesh = BoxMesh.new()
    box.material = mat
    for c: Dictionary in _chunks.values():
        var boxes: Array = c["boxes"]
        if boxes.is_empty():
            continue
        var center: Vector3 = c["center"]
        var mm: MultiMesh = MultiMesh.new()
        mm.transform_format = MultiMesh.TRANSFORM_3D
        mm.use_colors = true
        mm.mesh = box
        mm.instance_count = boxes.size()
        for i in range(boxes.size()):
            var t: Transform3D = boxes[i]
            t.origin -= center
            mm.set_instance_transform(i, t)
            mm.set_instance_color(i, c["colors"][i])
        var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
        node.multimesh = mm
        node.position = center
        node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        node.visible = false
        add_child(node)
        c["proxy"] = node


func get_stats() -> Dictionary:
    var count: Array[int] = [0, 0, 0]
    for c: Dictionary in _chunks.values():
        var state: int = c["state"]
        count[state] += 1
    return {"culled_chunks": count[0], "detail_chunks": count[1], "proxy_chunks": count[2]}


func _chunk(pos: Vector3) -> Dictionary:
    var key: Vector2i = Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))
    if not _chunks.has(key):
        _chunks[key] = {"center": Vector3((key.x + 0.5) * CELL, 0.0, (key.y + 0.5) * CELL),
            "radius": CELL * 0.5, "detail": [], "boxes": [], "colors": [], "proxy": null, "state": 1}
    return _chunks[key]


func _world_xf(node: Node3D) -> Transform3D:
    var xf: Transform3D = node.transform
    var p: Node = node.get_parent()
    while p is Node3D:
        xf = (p as Node3D).transform * xf
        p = p.get_parent()
    return xf


func _add_visual(geo: GeometryInstance3D, make_proxy: bool) -> void:
    if not geo.visible:
        return
    var mesh: Mesh = null
    if geo is MeshInstance3D:
        mesh = (geo as MeshInstance3D).mesh
        if mesh == null or mesh.get_surface_count() == 0:
            return
    elif geo is MultiMeshInstance3D:
        var mm: MultiMesh = (geo as MultiMeshInstance3D).multimesh
        if mm == null or mm.mesh == null or mm.mesh.get_surface_count() == 0:
            return
        mesh = mm.mesh
    var box: AABB = _world_xf(geo) * geo.get_aabb()
    var span: float = maxf(box.size.x, box.size.z)
    # Jalan, lantai, dan mesh gabungan raksasa selalu tampil.
    if span > 220.0 or (box.size.y < 0.6 and span > 20.0):
        return
    if mesh != null:
        var part: Vector3 = mesh.get_aabb().size
        if maxf(part.x, maxf(part.y, part.z)) < 4.0:
            geo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    var mid: Vector3 = box.get_center()
    var c: Dictionary = _chunk(mid)
    c["detail"].append(geo)
    var center: Vector3 = c["center"]
    var reach: float = Vector2(mid.x - center.x, mid.z - center.z).length() + span * 0.5
    c["radius"] = clampf(reach, c["radius"], 115.0)
    if make_proxy and geo is MeshInstance3D and box.size.y >= 3.0 and span >= 4.0 and span <= 30.0:
        var mat: Material = geo.material_override
        if mat == null and mesh != null and mesh.get_surface_count() > 0:
            mat = mesh.surface_get_material(0)
        var color: Color = DEFAULT_COLOR
        if mat is StandardMaterial3D:
            color = (mat as StandardMaterial3D).albedo_color
        c["boxes"].append(Transform3D(Basis.from_scale(box.size), mid))
        c["colors"].append(color)


func _process(delta: float) -> void:
    if _headless:
        return
    var cam: Camera3D = get_viewport().get_camera_3d()
    if cam == null:
        return
    var t0: int = Time.get_ticks_usec()
    _timer += delta
    var pos: Vector3 = cam.global_position
    var fwd: Vector3 = -cam.global_transform.basis.z
    var rig: Node = get_tree().get_first_node_in_group("camera_rig")
    if rig != null and rig.has_method("get_cam_pos") and rig.has_method("get_cam_forward"):
        pos = rig.call("get_cam_pos")
        fwd = rig.call("get_cam_forward")
    _update_tiers(pos, fwd)
    var pm: Dictionary = Engine.get_meta("perf_ms") if Engine.has_meta("perf_ms") else {}
    pm["hlod"] = float(Time.get_ticks_usec() - t0) / 1000.0
    Engine.set_meta("perf_ms", pm)


func _update_tiers(pos: Vector3, fwd: Vector3) -> void:
    if _timer < 0.25 and pos.distance_squared_to(_last_pos) <= 9.0 and fwd.dot(_last_fwd) >= 0.990:
        return
    _timer = 0.0
    _last_pos = pos
    _last_fwd = fwd
    var flat: Vector2 = Vector2(fwd.x, fwd.z)
    flat = flat.normalized() if flat.length() > 0.1 else Vector2.ZERO
    for c: Dictionary in _chunks.values():
        var center: Vector3 = c["center"]
        var off: Vector2 = Vector2(center.x - pos.x, center.z - pos.z)
        var dist: float = off.length()
        var edge: float = maxf(dist - float(c["radius"]), 0.0)
        var facing: float = flat.dot(off / dist) if dist > 0.001 else 1.0
        var has_proxy: bool = c["proxy"] != null
        var state: int = 0
        if edge <= NEAR or (edge <= CONE_FAR and facing >= CONE_DOT):
            state = 1
        elif has_proxy and edge <= PROXY_FAR and (edge <= SIDE_FAR or facing >= SIDE_DOT):
            state = 2
        if state == int(c["state"]):
            continue
        c["state"] = state
        for item: Variant in c["detail"]:
            if is_instance_valid(item):
                item.visible = state == 1
        if has_proxy:
            c["proxy"].visible = state == 2
