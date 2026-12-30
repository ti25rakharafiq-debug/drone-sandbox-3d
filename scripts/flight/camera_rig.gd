class_name CameraRig
extends Node3D

const MODES: Array[String] = ["FPV", "CHASE", "ORBIT"]
const BLAST_PULL_BACK := 3.5
const BLAST_LIFT := 1.2
const BLAST_MAX_TURN := 0.6  # radian, batas belokan pandangan ke ledakan
const CONE_ALWAYS_DIST := 14.0  # objek sedekat ini selalu dianggap di depan

var uptilt_deg := 22.0
var fpv_fov := 110.0
## true = kamera CHASE lebih lembut; false = respons seperti semula.
var chase_soft := true

var _target: Node3D = null
var _mesh: Node3D = null
var _camera: Camera3D
var _mode := "CHASE"
var _shake := 0.0
var _shake_time := 0.0
var _orbit_yaw := 0.0
var _orbit_pitch := -0.35
var _orbit_dist := 5.0
var _snap := true
var _chase_yaw := 0.0
# Posisi ikut CHASE tanpa offset ledakan, agar offset tidak menumpuk.
var _chase_pos := Vector3.ZERO
var _shake_phase := 0.0
var _blast_active := false
var _blast_blend := 0.0
var _blast_goal := Vector3.ZERO
var _blast_pos := Vector3.ZERO
# Cache kamera, diisi 1x per physics tick.
var _cached_cam_pos := Vector3.ZERO
var _cached_cam_fwd := Vector3.FORWARD
var _cache_valid := false


func _ready() -> void:
    add_to_group("camera_rig")
    top_level = true
    process_physics_priority = 100
    _camera = Camera3D.new()
    _camera.near = 0.25
    _camera.far = 1000.0
    add_child(_camera)
    _camera.make_current()


func attach_target(drone_node: Node3D, mesh_builder: Node3D = null) -> void:
    _target = drone_node
    _mesh = mesh_builder
    _snap = true
    _blast_active = false
    _blast_blend = 0.0


func cycle_mode() -> String:
    set_mode(MODES[(MODES.find(_mode) + 1) % MODES.size()])
    return _mode


func set_mode(mode: String) -> void:
    if MODES.has(mode.to_upper()):
        _mode = mode.to_upper()
        _snap = true


func get_mode() -> String:
    return _mode


func set_fpv_fov(value: float) -> void:
    fpv_fov = clampf(value, 60.0, 170.0)


func add_shake(strength: float, duration: float = 0.35) -> void:
    _shake = clampf(_shake + strength, 0.0, 1.5)
    _shake_time = maxf(_shake_time, maxf(duration, 0.01))


func set_blast_focus(active: bool, focus_pos: Vector3 = Vector3.ZERO) -> void:
    if active:
        _blast_goal = focus_pos
        if _blast_blend <= 0.0:
            _blast_pos = focus_pos
    _blast_active = active


## Posisi dunia kamera aktif rig ini.
func get_cam_pos() -> Vector3:
    if not _cache_valid:
        _refresh_cache()
    if _cache_valid:
        return _cached_cam_pos
    return global_position if is_inside_tree() else position


## Arah pandang kamera, diperbarui tiap physics step.
func get_cam_forward() -> Vector3:
    if not _cache_valid:
        _refresh_cache()
    return _cached_cam_fwd


func _refresh_cache() -> void:
    if _camera == null or not _camera.is_inside_tree():
        _cache_valid = false
        return
    _cached_cam_pos = _camera.global_position
    _cached_cam_fwd = -_camera.global_transform.basis.z.normalized()
    _cache_valid = true


## Gelembung dekat selalu true; sisanya dibatasi jarak dan sudut pandang datar (XZ).
## Tanpa kamera hasilnya true.
func is_in_triangle_pov(world_pos: Vector3, max_dist: float, min_dot: float, near_bubble: float = 42.0) -> bool:
    if not _cache_valid:
        _refresh_cache()
        if not _cache_valid:
            return true
    var dist_sq := _cached_cam_pos.distance_squared_to(world_pos)
    if dist_sq <= near_bubble * near_bubble:
        return true
    if dist_sq > max_dist * max_dist:
        return false
    var offset := world_pos - _cached_cam_pos
    var flat_fwd := Vector2(_cached_cam_fwd.x, _cached_cam_fwd.z)
    var flat_off := Vector2(offset.x, offset.z)
    var fwd_sq := flat_fwd.length_squared()
    # Kamera hampir tegak lurus ke bawah/atas: arah datar tidak bermakna, pakai 3D.
    if fwd_sq < 0.04:
        return _cached_cam_fwd.dot(offset) >= min_dot * sqrt(dist_sq)
    return flat_fwd.dot(flat_off) >= min_dot * sqrt(fwd_sq * flat_off.length_squared())


## Untuk throttling AI/animasi saja. JANGAN dipakai menyembunyikan mesh.
## Tanpa kamera hasilnya true agar tidak ada yang dibekukan keliru.
func is_in_forward_cone(world_pos: Vector3, max_dist: float = 420.0, min_dot: float = -0.2) -> bool:
    if not _cache_valid:
        _refresh_cache()
        if not _cache_valid:
            return true
    var dist_sq := _cached_cam_pos.distance_squared_to(world_pos)
    if dist_sq <= CONE_ALWAYS_DIST * CONE_ALWAYS_DIST:
        return true
    if dist_sq > max_dist * max_dist:
        return false
    return _cached_cam_fwd.dot(world_pos - _cached_cam_pos) >= min_dot * sqrt(dist_sq)


func _unhandled_input(event: InputEvent) -> void:
    if _mode != "ORBIT":
        return
    if event is InputEventMouseMotion:
        if event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT):
            _orbit_yaw -= event.relative.x * 0.008
            _orbit_pitch = clampf(_orbit_pitch - event.relative.y * 0.006, -1.4, 0.3)
    elif event is InputEventMouseButton and event.pressed:
        if event.button_index == MOUSE_BUTTON_WHEEL_UP:
            _orbit_dist = maxf(_orbit_dist - 0.5, 1.5)
        elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            _orbit_dist = minf(_orbit_dist + 0.5, 20.0)


func _physics_process(delta: float) -> void:
    if _target == null or not is_instance_valid(_target) or not _target.is_inside_tree():
        _refresh_cache()
        return
    var pos := _target.global_position
    _blast_blend = lerpf(_blast_blend, 1.0 if _blast_active else 0.0, 1.0 - exp(-3.5 * delta))
    if not _blast_active and _blast_blend < 0.001:
        _blast_blend = 0.0
    _blast_pos = _blast_pos.lerp(_blast_goal, 1.0 - exp(-6.0 * delta))
    match _mode:
        "FPV":
            # Sudut pandang pilot tidak dipindah; hanya FOV sedikit melebar.
            _camera.global_transform = _fpv_transform()
            _camera.fov = minf(fpv_fov + 6.0 * _blast_blend, 170.0)
        "CHASE":
            _update_chase(pos, delta)
        "ORBIT":
            var rot := Basis(Vector3.UP, _orbit_yaw) * Basis(Vector3.RIGHT, _orbit_pitch)
            _place(pos + rot * Vector3(0.0, 0.0, _orbit_dist), pos, pos)
            _camera.fov = 70.0
    _snap = false
    _update_shake(delta)
    _refresh_cache()


func _update_shake(delta: float) -> void:
    if _shake_time > 0.0:
        _shake = move_toward(_shake, 0.0, _shake * delta / maxf(_shake_time, delta))
        _shake_time = maxf(_shake_time - delta, 0.0)
    else:
        _shake = 0.0
    # Getaran berbasis sinus (kontinu), bukan acak tiap tick, agar tidak jitter.
    _shake_phase = fmod(_shake_phase + delta * 50.0, TAU * 100.0)
    var amp := _shake * _shake * 0.07
    _camera.h_offset = sin(_shake_phase) * amp
    _camera.v_offset = sin(_shake_phase * 1.37 + 1.7) * amp


func _update_chase(pos: Vector3, delta: float) -> void:
    var back := _target.global_transform.basis.z
    back.y = 0.0
    if back.length() > 0.05:
        var yaw := atan2(back.x, back.z)
        if _snap or not chase_soft:
            _chase_yaw = yaw
        else:
            _chase_yaw = lerp_angle(_chase_yaw, yaw, 1.0 - exp(-6.0 * delta))
    elif _snap:
        _chase_yaw = 0.0
    var wanted := pos + Vector3(sin(_chase_yaw), 0.0, cos(_chase_yaw)) * 4.0 + Vector3.UP * 1.6
    if _snap:
        _chase_pos = wanted
    else:
        var follow := 1.0 - exp((-5.5 if chase_soft else -7.0) * delta)
        _chase_pos = _chase_pos.lerp(wanted, follow)
        if chase_soft:
            # Batasi ketertinggalan saat drone melaju kencang.
            _chase_pos = wanted + (_chase_pos - wanted).limit_length(2.5)
    _place(_chase_pos, pos, pos + Vector3.UP * 0.3)
    _camera.fov = 75.0


# Menaruh kamera luar; saat fokus ledakan, mundur sedikit dan menoleh ke ledakan.
func _place(base: Vector3, pos: Vector3, aim: Vector3) -> void:
    var away := (base - pos).normalized()
    var eye := base + (away * BLAST_PULL_BACK + Vector3.UP * BLAST_LIFT) * _blast_blend
    _camera.global_position = eye
    var point := aim
    if _blast_blend > 0.0:
        var from := (aim - eye).normalized()
        var to := (_blast_pos - eye).normalized()
        if not from.is_zero_approx() and not to.is_zero_approx():
            var angle := from.angle_to(to)
            var turn := minf(0.6, BLAST_MAX_TURN / maxf(angle, 0.001)) * _blast_blend
            point = eye + from.slerp(to, turn) * eye.distance_to(aim)
    _look(point)


func _look(point: Vector3) -> void:
    var dir := point - _camera.global_position
    # look_at gagal bila arah pandang sejajar sumbu UP.
    if dir.length() > 0.05 and absf(dir.normalized().y) < 0.999:
        _camera.look_at(point, Vector3.UP)


func _fpv_transform() -> Transform3D:
    var result := _target.global_transform * Transform3D(Basis(), Vector3(0.0, 0.06, -0.15))
    var local_basis := Basis()
    if _mesh != null and is_instance_valid(_mesh) and _mesh.has_method("get_camera_mount_transform"):
        var mount: Variant = _mesh.call("get_camera_mount_transform")
        if mount is Transform3D:
            # Asumsi: transform lokal terhadap mesh; jika jaraknya besar dianggap global.
            if mount.origin.length() > 2.0:
                result = mount
            else:
                result = _mesh.global_transform * mount
                local_basis = mount.basis
    var forward := -local_basis.z.normalized()
    if absf(forward.y) < 0.05:
        result.basis = result.basis * Basis(Vector3.RIGHT, deg_to_rad(clampf(uptilt_deg, 18.0, 25.0)))
    result.basis = result.basis.orthonormalized()
    return result
