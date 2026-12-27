class_name CameraRig
extends Node3D

const MODES: Array[String] = ["FPV", "CHASE", "ORBIT"]

var uptilt_deg := 22.0
var fpv_fov := 110.0
## true = kamera CHASE lebih lembut; false = respons seperti semula.
var chase_soft := true

var _target: Node3D = null
var _mesh: Node3D = null
var _camera: Camera3D
var _mode := "CHASE"
var _shake := 0.0
var _orbit_yaw := 0.0
var _orbit_pitch := -0.35
var _orbit_dist := 5.0
var _snap := true
var _chase_yaw := 0.0
var _shake_phase := 0.0


func _ready() -> void:
    top_level = true
    process_physics_priority = 100
    _camera = Camera3D.new()
    _camera.near = 0.2
    _camera.far = 1250.0
    add_child(_camera)
    _camera.make_current()


func attach_target(drone_node: Node3D, mesh_builder: Node3D = null) -> void:
    _target = drone_node
    _mesh = mesh_builder
    _snap = true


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


func add_shake(intensity: float) -> void:
    _shake = clampf(_shake + intensity, 0.0, 1.5)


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
        return
    var pos := _target.global_position
    var weight := 1.0 if _snap else 1.0 - exp(-7.0 * delta)
    match _mode:
        "FPV":
            _camera.global_transform = _fpv_transform()
            _camera.fov = fpv_fov
        "CHASE":
            _update_chase(pos, delta, weight)
        "ORBIT":
            var rot := Basis(Vector3.UP, _orbit_yaw) * Basis(Vector3.RIGHT, _orbit_pitch)
            _camera.global_position = pos + rot * Vector3(0.0, 0.0, _orbit_dist)
            _look(pos)
            _camera.fov = 70.0
    _snap = false
    _shake = move_toward(_shake, 0.0, 1.8 * delta)
    # Getaran berbasis sinus (kontinu), bukan acak tiap tick, agar tidak jitter.
    _shake_phase = fmod(_shake_phase + delta * 50.0, TAU * 100.0)
    var amp := _shake * _shake * 0.07
    _camera.h_offset = sin(_shake_phase) * amp
    _camera.v_offset = sin(_shake_phase * 1.37 + 1.7) * amp


func _update_chase(pos: Vector3, delta: float, weight: float) -> void:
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
    var follow := weight
    if chase_soft and not _snap:
        follow = 1.0 - exp(-5.5 * delta)
    var next := _camera.global_position.lerp(wanted, follow)
    if chase_soft:
        # Batasi ketertinggalan saat drone melaju kencang.
        next = wanted + (next - wanted).limit_length(2.5)
    _camera.global_position = next
    _look(pos + Vector3.UP * 0.3)
    _camera.fov = 75.0


func _look(point: Vector3) -> void:
    if _camera.global_position.distance_to(point) > 0.05:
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
