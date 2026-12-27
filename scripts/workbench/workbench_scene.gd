class_name WorkbenchScene
extends Node3D
## Studio 3D + logika workbench. Tidak membuat UI sendiri: semua UI ada di WorkbenchHUD.

const VALIDATOR = preload("res://scripts/workbench/assembly_validator.gd")
const STORAGE = preload("res://scripts/workbench/blueprint_storage.gd")
const HUD = preload("res://scripts/ui/workbench_hud.gd")
const UI = preload("res://scripts/ui/preset_browser_ui.gd")
const TUNING = preload("res://scripts/ui/tuning_panel_ui.gd")
const WIRING = preload("res://scripts/workbench/wiring_editor_ui.gd")
const BUILDER_PATH = "res://scripts/visuals/drone_mesh_builder.gd"
const TRUST_PATH = "res://scripts/net/trust_prompt_ui.gd"
const SLOTS = ["frame", "motor", "propeller", "esc", "fc", "battery", "camera", "vtx", "receiver", "payload"]
const BASE_Y = 0.25
const AUTO_ACCEPT_KEYS = ["auto_accept_pairing", "auto_accept", "auto_accept_trusted"]
const ZONE_ALIASES = {"kota": "city", "hutan": "forest", "militer": "military", "danau": "lake", "gurun": "desert"}

var cfg: Dictionary = {}
var spawn_zone: String = "city"

var _storage = STORAGE.new()
var _bus: Node
var _state: Node
var _hud: HUD
var _camera: Camera3D
var _com: MeshInstance3D
var _drone: Node3D
var _builder: Object
var _props: Array = []        # [Node3D, arah]
var _parts: Array = []        # hanya model cadangan
var _highlight: String = ""
var _yaw: float = 0.7
var _pitch: float = 0.55
var _dist: float = 0.85
var _dragging: bool = false
var _exploded: bool = false
var _spinning: bool = false
var _syncing: bool = false
var _connected: bool = false
var _phone: String = ""
var _phone_ip: String = ""
var _trust: Node

func _ready() -> void:
    _bus = get_node_or_null("/root/EventBus")
    _state = get_node_or_null("/root/GameState")
    _build_studio()
    var layer := CanvasLayer.new()
    layer.layer = 4
    add_child(layer)
    _hud = HUD.new()
    layer.add_child(_hud)
    _connect_hud()
    _connect_bus()
    _spawn_trust_prompt()

    var initial := _normalize(_read_state_config())
    var default_cfg: Dictionary = initial
    if _state != null:
        for m in ["get_default_drone_config", "get_default_config"]:
            if _state.has_method(m):
                default_cfg = _normalize(_state.call(m))
                break
    _hud.set_default_config(default_cfg)
    _apply_config(initial)
    _refresh_blueprints()
    _init_auto_accept()

    var timer := Timer.new()
    timer.wait_time = 1.0
    timer.autostart = true
    timer.timeout.connect(_refresh_network)
    add_child(timer)
    _refresh_network()

# ---------- Sambungan signal ----------
func _connect_hud() -> void:
    _hud.part_changed.connect(_on_part_changed)
    _hud.slot_focused.connect(highlight_slot)
    _hud.preset_chosen.connect(_on_preset_chosen)
    _hud.tuning_updated.connect(_on_tuning_updated)
    _hud.wiring_updated.connect(_on_wiring_updated)
    _hud.battery_offset_changed.connect(_on_offset_changed)
    _hud.battery_offset_committed.connect(_on_offset_committed)
    _hud.launch_flight_requested.connect(_on_launch)
    _hud.explode_toggled.connect(_on_explode)
    _hud.test_spin_toggled.connect(func(on: bool):
        _spinning = on
        if on and _props.is_empty():
            _hud.show_message("Node baling-baling tidak ditemukan di DroneMeshBuilder"))
    _hud.save_blueprint_requested.connect(_on_save)
    _hud.load_blueprint_requested.connect(_on_load)
    _hud.delete_blueprint_requested.connect(_on_delete)
    _hud.copy_json_requested.connect(func():
        DisplayServer.clipboard_set(_storage.export_config_clipboard(cfg))
        _hud.show_message("Config JSON disalin"))
    _hud.import_json_requested.connect(_on_import)
    _hud.auto_accept_toggled.connect(_on_auto_accept)
    _hud.android_preview_requested.connect(_on_android_preview)

func _connect_bus() -> void:
    if _bus == null:
        return
    var links := {
        "drone_config_changed": _on_config_changed,
        "android_connection_changed": _on_android_connection_changed,
        "pairing_status_changed": _on_pairing_status_changed,
    }
    for sig: String in links:
        if _bus.has_signal(sig):
            _bus.connect(sig, links[sig])

func _on_android_connection_changed(connected: bool, label: String, _pair_code: String) -> void:
    _set_link(connected, label, "")

func _on_pairing_status_changed(connected: bool, device_name: String, ip: String) -> void:
    _set_link(connected, device_name, ip)

func _set_link(connected: bool, device_name: String, ip: String) -> void:
    _connected = connected
    if not connected:
        _phone = ""
        _phone_ip = ""
    else:
        if device_name != "":
            _phone = device_name
        if ip != "":
            _phone_ip = ip
    if is_instance_valid(_trust):
        _trust.set("visible", false)
    _refresh_network()

func _state_value(keys: Array, fallback: Variant) -> Variant:
    if _state != null:
        for k in keys:
            if k in _state:
                return _state.get(k)
    return fallback

## Status koneksi dari server PC (grup "pc_net_server"), aman bila method belum ada.
func _server_link() -> Dictionary:
    var link := {"connected": false, "name": "", "ip": ""}
    var server: Node = get_tree().get_first_node_in_group("pc_net_server")
    if server == null:
        return link
    if server.has_method("get_status"):
        var status: Variant = server.call("get_status")
        if status is Dictionary:
            link.connected = bool(status.get("connected", status.get("client_connected", status.get("linked", false))))
            link.name = str(status.get("client_name", status.get("device_name", status.get("name", ""))))
            link.ip = str(status.get("client_ip", status.get("device_ip", status.get("ip", ""))))
    if server.has_method("is_client_connected") and bool(server.call("is_client_connected")):
        link.connected = true
    if link.name == "" and server.has_method("get_client_name"):
        link.name = str(server.call("get_client_name"))
    return link

func _first_filled(values: Array) -> String:
    for v in values:
        if str(v) != "":
            return str(v)
    return ""

func _refresh_network() -> void:
    if _hud == null or not is_inside_tree():
        return
    var server := _server_link()
    var state_on := bool(_state_value(["android_connected", "phone_connected"], false))
    var connected: bool = _connected or state_on or bool(server.connected)
    var phone := _first_filled([_state_value(["android_device_name", "android_name"], ""), server.name, _phone])
    var phone_ip := _first_filled([_state_value(["android_ip"], ""), server.ip, _phone_ip])
    var label := phone if phone != "" else "Android"
    if phone_ip != "":
        label += " (%s)" % phone_ip
    var code := str(_state_value(["session_pair_code", "pair_id"], ""))
    _hud.set_android_status(connected, label, code)
    var preferred: Array = []
    var others: Array = []
    for ip in IP.get_local_addresses():
        if ip.count(".") != 3 or ip.begins_with("127.") or ip.begins_with("169.254."):
            continue
        var second := int(ip.get_slice(".", 1))
        if ip.begins_with("192.168."):
            preferred.append(ip)
        elif ip.begins_with("10.") or (ip.begins_with("172.") and second >= 16 and second <= 31):
            others.append(ip)
    _hud.set_ip_list(preferred + others)

func _init_auto_accept() -> void:
    var enabled: bool = PCNetServer.auto_accept
    for k in AUTO_ACCEPT_KEYS:
        if _state != null and k in _state:
            enabled = bool(_state.get(k))
            break
    PCNetServer.auto_accept = enabled
    _hud.set_auto_accept(enabled, true)

func _on_auto_accept(on: bool) -> void:
    PCNetServer.auto_accept = on
    if _state == null:
        return
    if _state.has_method("set_auto_accept_pairing"):
        _state.call("set_auto_accept_pairing", on)
        return
    for k in AUTO_ACCEPT_KEYS:
        if k in _state:
            _state.set(k, on)

func _spawn_trust_prompt() -> void:
    var forced: bool = _state != null and _state.get("force_android_ui") == true
    if OS.has_feature("mobile") or forced or not ResourceLoader.exists(TRUST_PATH):
        return
    if get_tree().root.find_child("TrustPromptUI", true, false) != null:
        return
    var script: Script = load(TRUST_PATH)
    if script == null or not script.can_instantiate():
        return
    var inst: Object = script.new()
    if not inst is Node:
        return
    inst.name = "TrustPromptUI"
    _trust = inst
    # Tersembunyi sampai ada permintaan pairing.
    inst.set("visible", false)
    if inst is Control:
        inst.mouse_filter = Control.MOUSE_FILTER_IGNORE
    if inst is CanvasLayer:
        inst.layer = 100
        add_child(inst)
    else:
        var top := CanvasLayer.new()
        top.layer = 100
        add_child(top)
        top.add_child(inst)
    if _bus == null:
        return
    # Disambungkan setelah add_child supaya berjalan sesudah handler milik TrustPromptUI.
    if _bus.has_signal("pairing_requested"):
        _bus.connect("pairing_requested", func(_info: Dictionary): _show_trust_prompt())
    if _bus.has_signal("pairing_request_received"):
        _bus.connect("pairing_request_received", func(_id: String, _n: String, _ip: String, _port: int): _show_trust_prompt())

func _show_trust_prompt() -> void:
    if is_instance_valid(_trust):
        _trust.set("visible", true)

# ---------- Config ----------
func _read_state_config() -> Dictionary:
    if _state != null:
        var value: Variant = _state.get("drone_config")
        if value is Dictionary:
            return value.duplicate(true)
    return {}

func _part_data(slot: String, id: String) -> Dictionary:
    for p in UI.list_parts(slot):
        if str(p.get("id", "")) == id:
            return p
    return {}

func _motor_count_of(frame: Dictionary, fallback: int) -> int:
    for k in ["motor_count", "motors", "arm_count", "arms"]:
        if frame.has(k) and int(frame[k]) in [4, 6, 8]:
            return int(frame[k])
    return fallback if fallback in [4, 6, 8] else 4

func _normalize(source: Variant) -> Dictionary:
    var out: Dictionary = source.duplicate(true) if source is Dictionary else {}
    var parts: Dictionary = out.get("parts", {}).duplicate()
    if parts.has("prop") and not parts.has("propeller"):
        parts["propeller"] = parts["prop"]
    parts.erase("prop")
    for slot in SLOTS:
        if parts.has(slot):
            continue
        if out.get(slot) is String:
            parts[slot] = out[slot]
        elif slot == "payload":
            parts[slot] = "none"
        elif slot == "camera" or slot == "vtx":
            parts[slot] = ("cam" if slot == "camera" else "vtx") + "_none"
        else:
            var options: Array = UI.list_parts(slot)
            if not options.is_empty():
                parts[slot] = str(options[0].get("id", ""))
    out["parts"] = parts
    var frame := _part_data("frame", str(parts.get("frame", "")))
    out["motor_count"] = _motor_count_of(frame, int(out.get("motor_count", 4)))
    var offset: Vector3 = VALIDATOR.to_vec3(out.get("battery_offset", Vector3.ZERO))
    out["battery_offset"] = [offset.x, offset.y, offset.z]
    out["wiring"] = WIRING.normalize(out.get("wiring", {}))
    out["tuning"] = TUNING.normalize(out.get("tuning", {}))
    var layout: Variant = out.get("motor_layout", [])
    if not layout is Array or layout.size() != out["motor_count"]:
        out["motor_layout"] = _make_layout(out["motor_count"], float(frame.get("arm_len_m", frame.get("arm_length_m", 0.11))), out["wiring"])
    else:
        for i in layout.size():
            layout[i]["pin"] = str(out["wiring"].get("m%d_pin" % (i + 1), ""))
    return out

func _make_layout(count: int, arm: float, wiring: Dictionary) -> Array:
    var layout: Array = []
    for i in count:
        var a := TAU * (i + 0.5) / count
        layout.append({"idx": i + 1, "pos": [sin(a) * arm, 0.0, cos(a) * arm],
            "dir": 1 if i % 2 == 0 else -1, "pin": str(wiring.get("m%d_pin" % (i + 1), ""))})
    return layout

func _apply_config(new_cfg: Dictionary) -> void:
    cfg = new_cfg
    _rebuild_drone()
    var report := _report()
    _hud.bind_config(cfg, report)

func _report() -> Dictionary:
    var report: Dictionary = VALIDATOR.validate(cfg)
    var stats: Dictionary = report.get("stats", report.get("metrics", {}))
    _com.position = Vector3(0, BASE_Y, 0) + VALIDATOR.to_vec3(stats.get("com_offset", Vector3.ZERO))
    return report

func _push_state() -> void:
    if _state != null and _state.has_method("set_drone_config"):
        _syncing = true
        _state.call("set_drone_config", cfg.duplicate(true))
        _syncing = false

func _on_config_changed(new_cfg: Variant = null) -> void:
    if not _syncing:
        _apply_config(_normalize(new_cfg if new_cfg is Dictionary else _read_state_config()))

func _on_part_changed(slot: String, part_id: String) -> void:
    var next: Dictionary = cfg.duplicate(true)
    next["parts"][slot] = part_id
    if slot == "frame":
        next.erase("motor_layout")
    _apply_config(_normalize(next))
    _push_state()

func _on_preset_chosen(preset: Dictionary) -> void:
    _apply_config(_normalize(preset))
    _push_state()

func _on_tuning_updated(tuning: Dictionary) -> void:
    cfg["tuning"] = tuning
    _push_state()
    _hud.set_report(_report())

func _on_wiring_updated(wiring: Dictionary) -> void:
    cfg["wiring"] = wiring
    for motor in cfg.get("motor_layout", []):
        motor["pin"] = str(wiring.get("m%d_pin" % int(motor.get("idx", 0)), ""))
    _push_state()
    _hud.set_report(_report())

func _on_offset_changed(offset: Vector3) -> void:
    var old: Vector3 = VALIDATOR.to_vec3(cfg.get("battery_offset", Vector3.ZERO))
    cfg["battery_offset"] = [offset.x, offset.y, offset.z]
    var battery := _drone.find_child("BatteryGroup", true, false) as Node3D
    if battery == null:
        battery = _drone.find_child("BatteryVisual", true, false) as Node3D
    if battery != null:
        battery.position += offset - old
    _hud.set_report(_report())

func _on_offset_committed() -> void:
    _push_state()
    _rebuild_drone()  # sinkronkan posisi "home" untuk explode view

# ---------- Aksi ----------
func _on_launch(zone: String) -> void:
    var report := _report()
    if not bool(report.get("can_fly", false)):
        _hud.set_report(report)
        _hud.show_message("Belum bisa terbang: " + "; ".join(PackedStringArray(report.get("errors", []))))
        return
    spawn_zone = str(ZONE_ALIASES.get(zone, zone))
    if _state != null and "active_zone" in _state:
        _state.set("active_zone", spawn_zone)
    _push_state()
    # Pesan ditampilkan sebelum pindah mode: setelah itu scene ini bisa sudah dilepas.
    _hud.show_message("Meluncur ke zona: " + spawn_zone + "...")
    if _bus != null and _bus.has_signal("flight_spawn_requested"):
        _bus.emit_signal("flight_spawn_requested", cfg.duplicate(true), spawn_zone)
    _change_mode("flight")

func _change_mode(mode: String) -> void:
    if _state != null and _state.has_method("set_mode"):
        _state.call("set_mode", mode)
    elif _bus != null and _bus.has_signal("mode_change_requested"):
        _bus.emit_signal("mode_change_requested", mode)
    else:
        _hud.show_message("Tidak bisa pindah mode: GameState/EventBus tidak tersedia")

func _refresh_blueprints() -> void:
    _hud.set_blueprint_list(_storage.list_blueprints())

func _on_save(bp_name: String) -> void:
    cfg["name"] = bp_name
    var result: Dictionary = _storage.save_blueprint(cfg)
    if result.get("ok", false):
        cfg["id"] = str(result.get("path", "")).get_file().trim_suffix(".json")
        _refresh_blueprints()
        _hud.show_message("Tersimpan: " + str(result.get("path", "")))
    else:
        _hud.show_message("Gagal simpan: " + str(result.get("err", "")))

func _on_load(file_name: String) -> void:
    var loaded: Dictionary = _storage.load_blueprint(file_name)
    if loaded.is_empty():
        _hud.show_message("File blueprint rusak")
        return
    _apply_config(_normalize(loaded))
    _push_state()

func _on_delete(file_name: String) -> void:
    if _storage.delete_blueprint(file_name):
        _refresh_blueprints()
    else:
        _hud.show_message("Gagal menghapus " + file_name)

func _on_import() -> void:
    var loaded: Dictionary = _storage.import_config_text(DisplayServer.clipboard_get())
    if loaded.is_empty():
        _hud.show_message("Clipboard bukan JSON config yang valid")
        return
    _apply_config(_normalize(loaded))
    _push_state()

func _on_android_preview() -> void:
    _push_state()
    if _state != null and "force_android_ui" in _state:
        _state.set("force_android_ui", true)
    _change_mode("android_controller")

# ---------- Studio 3D ----------
func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color = color
    m.metallic = 0.3
    m.roughness = 0.55
    if unshaded:
        m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    return m

func _mesh(parent: Node3D, mesh: Mesh, color: Color, pos: Vector3, unshaded: bool = false) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    mi.mesh = mesh
    mi.material_override = _material(color, unshaded)
    mi.position = pos
    parent.add_child(mi)
    return mi

func _box(size: Vector3) -> BoxMesh:
    var b := BoxMesh.new()
    b.size = size
    return b

func _build_studio() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.055, 0.065, 0.085)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.35, 0.38, 0.45)
    var world := WorldEnvironment.new()
    world.environment = env
    add_child(world)
    for spec in [[Vector3(-50, -35, 0), Color(1.0, 0.95, 0.88), 1.1], [Vector3(-25, 60, 0), Color(0.6, 0.7, 1.0), 0.45], [Vector3(-30, 180, 0), Color(0.5, 0.9, 1.0), 0.7]]:
        var light := DirectionalLight3D.new()
        light.rotation_degrees = spec[0]
        light.light_color = spec[1]
        light.light_energy = spec[2]
        add_child(light)
    _mesh(self, _box(Vector3(1.6, 0.04, 1.2)), Color(0.12, 0.14, 0.17), Vector3(0, -0.02, 0))
    for i in range(-8, 9):
        _mesh(self, _box(Vector3(0.002, 0.001, 1.2)), Color(0.22, 0.27, 0.33), Vector3(i * 0.1, 0.001, 0), true)
    for i in range(-6, 7):
        _mesh(self, _box(Vector3(1.6, 0.001, 0.002)), Color(0.22, 0.27, 0.33), Vector3(0, 0.001, i * 0.1), true)
    var sphere := SphereMesh.new()
    sphere.radius = 0.012
    sphere.height = 0.024
    _com = _mesh(self, sphere, Color.RED, Vector3(0, BASE_Y, 0), true)
    _com.material_override.no_depth_test = true
    _com.material_override.render_priority = 10
    _camera = Camera3D.new()
    _camera.fov = 50.0
    _camera.near = 0.01
    add_child(_camera)
    _camera.current = true
    _update_camera()

func _update_camera() -> void:
    var target := Vector3(0, BASE_Y, 0)
    var dir := Vector3(cos(_pitch) * sin(_yaw), sin(_pitch), cos(_pitch) * cos(_yaw))
    _camera.look_at_from_position(target + dir * _dist, target, Vector3.UP)
    _camera.h_offset = -0.045 * _dist  # panel kiri lebih lebar dari panel kanan

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseButton:
        if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
            _dragging = event.pressed
            if event.pressed:
                get_viewport().gui_release_focus()
        elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
            _zoom(0.9)
        elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            _zoom(1.1)
    elif event is InputEventMouseMotion and _dragging:
        if event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT) == 0:
            _dragging = false
            return
        _yaw -= event.relative.x * 0.008
        _pitch = clampf(_pitch + event.relative.y * 0.008, -0.2, 1.45)
        _update_camera()
    elif event is InputEventMagnifyGesture:
        _zoom(1.0 / maxf(event.factor, 0.1))

func _zoom(factor: float) -> void:
    _dist = clampf(_dist * factor, 0.3, 2.5)
    _update_camera()

# ---------- Drone ----------
func _rebuild_drone() -> void:
    if _drone != null:
        remove_child(_drone)
        _drone.queue_free()
    _drone = Node3D.new()
    _drone.position.y = BASE_Y
    add_child(_drone)
    _parts.clear()
    _props.clear()
    _builder = null
    if not _try_builder():
        _build_fallback()
    _collect_props(_drone)
    if _exploded:
        _apply_explode()
    if _highlight != "":
        highlight_slot(_highlight)

func _try_builder() -> bool:
    if not ResourceLoader.exists(BUILDER_PATH):
        return false
    var script: Script = load(BUILDER_PATH)
    if script == null or not script.can_instantiate():
        return false
    var inst: Object = script.new()
    if inst is Node:
        _drone.add_child(inst)
    var result: Variant = null
    for m in script.get_script_method_list():
        var required: int = m.args.size() - m.default_args.size()
        if m.name in ["build", "build_drone", "build_from_config", "rebuild"] and m.args.size() >= 1 and required <= 1:
            result = inst.call(m.name, cfg.duplicate(true))
            break
    if result is Node3D and result != inst and result.get_parent() == null:
        _drone.add_child(result)
    if _drone.find_children("*", "MeshInstance3D", true, false).is_empty():
        if inst is Node:
            _drone.remove_child(inst)
            inst.queue_free()
        return false
    _builder = inst
    return true

## Hanya node baling-baling individual; grup seperti "PropsGroup" dilewati.
func _collect_props(root: Node) -> void:
    var pattern := RegEx.new()
    pattern.compile("^(prop|propeller|rotor)([ _]?(pivot|hub|spin|node))?[ _]?(m?\\d+)?([ _]?(pivot|hub|spin))?$")
    var queue: Array = root.get_children()
    while not queue.is_empty():
        var node: Node = queue.pop_front()
        var lower := str(node.name).to_lower()
        var tagged := node.is_in_group("propeller") or node.has_meta("is_prop")
        if node is Node3D and (tagged or pattern.search(lower) != null):
            var index := _props.size()
            var digits := ""
            for ch in lower:
                if ch.is_valid_int():
                    digits += ch
            if digits != "":
                index = maxi(0, int(digits) - 1)
            var layout: Array = cfg.get("motor_layout", [])
            var dir := 1.0 if index % 2 == 0 else -1.0
            if index < layout.size():
                dir = float(layout[index].get("dir", dir))
            if bool(cfg.get("tuning", {}).get("prop_direction_reversed", false)):
                dir = -dir
            _props.append([node, dir])
        else:
            queue.append_array(node.get_children())

func _register(node: Node3D, offset: Vector3) -> void:
    node.set_meta("home", node.position)
    node.set_meta("explode", offset)
    _parts.append(node)

func _build_fallback() -> void:
    var frame := _part_data("frame", str(cfg.parts.get("frame", "")))
    var prop := _part_data("propeller", str(cfg.parts.get("propeller", "")))
    var arm := float(frame.get("arm_len_m", frame.get("arm_length_m", 0.11)))
    var radius := float(prop.get("diameter_m", 0.127)) * 0.5
    var offset: Vector3 = VALIDATOR.to_vec3(cfg.battery_offset)
    var blocks := [
        ["frame", Vector3(0.08, 0.012, 0.08), Color(0.16, 0.17, 0.2), Vector3.ZERO, Vector3.ZERO],
        ["esc", Vector3(0.04, 0.006, 0.04), Color(0.15, 0.55, 0.3), Vector3(0, 0.014, 0), Vector3(0, 0.07, 0)],
        ["fc", Vector3(0.036, 0.006, 0.036), Color(0.15, 0.35, 0.8), Vector3(0, 0.028, 0), Vector3(0, 0.13, 0)],
        ["battery", Vector3(0.035, 0.03, 0.08), Color(0.9, 0.65, 0.1), offset + Vector3(0, -0.024, 0), Vector3(0, -0.12, 0)]]
    for b in blocks:
        var mi := _mesh(_drone, _box(b[1]), b[2], b[3])
        mi.set_meta("slot", b[0])
        if b[0] == "battery":
            mi.name = "BatteryVisual"
        _register(mi, b[4])
    var count := int(cfg.motor_count)
    for i in count:
        var a := TAU * (i + 0.5) / count
        var dir := Vector3(sin(a), 0, cos(a))
        var beam := _mesh(_drone, _box(Vector3(0.014, 0.008, arm)), Color(0.22, 0.23, 0.27), dir * arm * 0.5)
        beam.rotation.y = a
        beam.set_meta("slot", "frame")
        _register(beam, dir * 0.03)
        var motor := _mesh(_drone, _box(Vector3(0.028, 0.022, 0.028)), Color(0.7, 0.72, 0.76), dir * arm + Vector3(0, 0.015, 0))
        motor.set_meta("slot", "motor")
        _register(motor, dir * 0.07 + Vector3(0, 0.05, 0))
        var hub := Node3D.new()
        hub.name = "Prop%d" % (i + 1)
        hub.position = dir * arm + Vector3(0, 0.032, 0)
        _drone.add_child(hub)
        var blade := _mesh(hub, _box(Vector3(radius * 2.0, 0.002, 0.012)), Color(0.2, 0.75, 1.0) if i % 2 == 0 else Color(1.0, 0.4, 0.3), Vector3.ZERO)
        blade.set_meta("slot", "propeller")
        _register(hub, dir * 0.07 + Vector3(0, 0.14, 0))

func _on_explode(enabled: bool) -> void:
    _exploded = enabled
    _apply_explode()

func _apply_explode() -> void:
    if _builder != null:
        if not _builder.has_method("toggle_exploded_view"):
            _hud.show_message("DroneMeshBuilder belum punya toggle_exploded_view()")
            return
        for m in _builder.get_method_list():
            if m.name == "toggle_exploded_view":
                if m.args.size() >= 1:
                    _builder.call("toggle_exploded_view", _exploded)
                elif bool(_builder.get_meta("exploded", false)) != _exploded:
                    _builder.call("toggle_exploded_view")
                _builder.set_meta("exploded", _exploded)
                return
    for node in _parts:
        var goal: Vector3 = node.get_meta("home")
        if _exploded:
            goal += node.get_meta("explode")
        node.create_tween().tween_property(node, "position", goal, 0.35)

func highlight_slot(slot: String) -> void:
    _highlight = slot
    if _builder != null and _builder.has_method("set_part_highlight"):
        _builder.call("set_part_highlight", slot)
        return
    var glow := _material(Color(0.2, 1.0, 0.6, 0.55), true)
    glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    for mi in _drone.find_children("*", "MeshInstance3D", true, false):
        var node: Node = mi
        var hit := false
        while node != _drone and node != null and not hit:
            var lower := str(node.name).to_lower()
            hit = str(node.get_meta("slot", "")) == slot or lower.begins_with(slot)
            node = node.get_parent()
        mi.material_overlay = glow if hit else null

func _process(delta: float) -> void:
    if not _spinning:
        return
    for item in _props:
        if is_instance_valid(item[0]):
            item[0].rotate_y(item[1] * delta * 18.0)
