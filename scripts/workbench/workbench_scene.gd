class_name WorkbenchScene
extends Node3D

const VALIDATOR = preload("res://scripts/workbench/assembly_validator.gd")
const STORAGE = preload("res://scripts/workbench/blueprint_storage.gd")
const WIRING_UI = preload("res://scripts/workbench/wiring_editor_ui.gd")
const BUILDER_PATH = "res://scripts/visuals/drone_mesh_builder.gd"
const HUD_PATH = "res://scripts/ui/workbench_hud.gd"
const TRUST_PATH = "res://scripts/net/trust_prompt_ui.gd"
const ZONES = ["city", "forest", "military", "lake"]
const SLOTS = ["frame", "motor", "prop", "esc", "battery", "fc", "payload"]
const BASE_Y = 0.25

var cfg: Dictionary = {}
var spawn_zone: String = "city"
var _storage = STORAGE.new()
var _bus: Node
var _state: Node
var _drone: Node3D
var _builder: Object
var _wiring: Control
var _ui: CanvasLayer
var _camera: Camera3D
var _com: MeshInstance3D
var _status: RichTextLabel
var _sliders: Dictionary = {}
var _slider_labels: Dictionary = {}
var _parts: Array = []
var _props: Array = []
var _yaw: float = 0.7
var _pitch: float = 0.55
var _dist: float = 0.85
var _exploded: bool = false
var _spinning: bool = false
var _syncing: bool = false

func _ready() -> void:
    _bus = get_node_or_null("/root/EventBus")
    _state = get_node_or_null("/root/GameState")
    _build_studio()
    _build_ui()
    _attach_optional()
    if _bus != null and _bus.has_signal("drone_config_changed"):
        _bus.connect("drone_config_changed", _on_config_changed)
    _apply_config(_read_state_config())

func _read_state_config() -> Dictionary:
    if _state != null:
        var value = _state.get("drone_config")
        if value is Dictionary:
            return value.duplicate(true)
    return {}

func _on_config_changed(new_cfg = null) -> void:
    if _syncing:
        return
    _apply_config(new_cfg.duplicate(true) if new_cfg is Dictionary else _read_state_config())

func _apply_config(new_cfg: Dictionary) -> void:
    cfg = new_cfg
    if not cfg.has("wiring") or cfg["wiring"].is_empty():
        cfg["wiring"] = WIRING_UI.AUTO.duplicate()
        cfg["wiring"]["auto"] = true
    cfg["battery_offset"] = VALIDATOR.to_vec3(cfg.get("battery_offset", Vector3.ZERO))
    for axis in _sliders:
        _sliders[axis].set_value_no_signal(cfg["battery_offset"][axis])
    _wiring.set_config(cfg)
    _rebuild_drone()
    _refresh()

func _push_state() -> void:
    if _state != null and _state.has_method("set_drone_config"):
        _syncing = true
        _state.call("set_drone_config", cfg.duplicate(true))
        _syncing = false

# ---------- Studio 3D ----------
func _material(color: Color, metallic: float = 0.3, unshaded: bool = false) -> StandardMaterial3D:
    var m = StandardMaterial3D.new()
    m.albedo_color = color
    m.metallic = metallic
    m.roughness = 0.55
    if unshaded:
        m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    return m

func _mesh(parent: Node3D, mesh: Mesh, color: Color, pos: Vector3, unshaded: bool = false) -> MeshInstance3D:
    var mi = MeshInstance3D.new()
    mi.mesh = mesh
    mi.material_override = _material(color, 0.3, unshaded)
    mi.position = pos
    parent.add_child(mi)
    return mi

func _box(size: Vector3) -> BoxMesh:
    var b = BoxMesh.new()
    b.size = size
    return b

func _cylinder(radius: float, height: float) -> CylinderMesh:
    var c = CylinderMesh.new()
    c.top_radius = radius
    c.bottom_radius = radius
    c.height = height
    return c

func _build_studio() -> void:
    var env = Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.055, 0.065, 0.085)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.35, 0.38, 0.45)
    var world = WorldEnvironment.new()
    world.environment = env
    add_child(world)
    for spec in [[Vector3(-50, -35, 0), Color(1.0, 0.95, 0.88), 1.1], [Vector3(-25, 60, 0), Color(0.6, 0.7, 1.0), 0.45], [Vector3(-30, 180, 0), Color(0.5, 0.9, 1.0), 0.7]]:
        var light = DirectionalLight3D.new()
        light.rotation_degrees = spec[0]
        light.light_color = spec[1]
        light.light_energy = spec[2]
        add_child(light)
    _mesh(self, _box(Vector3(1.6, 0.04, 1.2)), Color(0.12, 0.14, 0.17), Vector3(0, -0.02, 0))
    for i in range(-8, 9):
        _mesh(self, _box(Vector3(0.002, 0.001, 1.2)), Color(0.22, 0.27, 0.33), Vector3(i * 0.1, 0.001, 0), true)
    for i in range(-6, 7):
        _mesh(self, _box(Vector3(1.6, 0.001, 0.002)), Color(0.22, 0.27, 0.33), Vector3(0, 0.001, i * 0.1), true)
    var sphere = SphereMesh.new()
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
    var target = Vector3(0, BASE_Y, 0)
    var dir = Vector3(cos(_pitch) * sin(_yaw), sin(_pitch), cos(_pitch) * cos(_yaw))
    _camera.look_at_from_position(target + dir * _dist, target, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT):
        _yaw -= event.relative.x * 0.008
        _pitch = clampf(_pitch + event.relative.y * 0.008, -0.2, 1.45)
        _update_camera()
    elif event is InputEventMouseButton and event.pressed:
        if event.button_index == MOUSE_BUTTON_WHEEL_UP:
            _zoom(0.9)
        elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            _zoom(1.1)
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
    if not _try_builder():
        _build_fallback()
    if _exploded:
        _apply_explode(false)

func _try_builder() -> bool:
    _builder = null
    if not ResourceLoader.exists(BUILDER_PATH):
        return false
    var script = load(BUILDER_PATH)
    if script == null or not script.can_instantiate():
        return false
    var inst = script.new()
    if inst is Node:
        _drone.add_child(inst)
    var result = null
    for m in script.get_script_method_list():
        var required = m["args"].size() - m["default_args"].size()
        if m["name"] in ["build", "build_drone", "build_from_config", "rebuild"] and m["args"].size() >= 1 and required <= 1:
            result = inst.call(m["name"], cfg.duplicate(true))
            break
    if result is Node3D and result != inst and result.get_parent() == null:
        _drone.add_child(result)
    var meshes = _drone.find_children("*", "MeshInstance3D", true, false)
    if meshes.is_empty():
        if inst is Node:
            _drone.remove_child(inst)
            inst.queue_free()
        return false
    _builder = inst
    var root: Node = _drone
    while root.get_child_count() == 1 and not (root.get_child(0) is MeshInstance3D):
        root = root.get_child(0)
    var index = 0
    for child in root.get_children():
        if child is Node3D:
            var y = 0.12 if index % 2 == 0 else -0.1
            _register(child, Vector3(child.position.x * 0.6, y, child.position.z * 0.6))
            index += 1
    for node in _drone.find_children("*rop*", "Node3D", true, false):
        if String(node.name).to_lower().begins_with("prop"):
            _props.append([node, 1.0 if _props.size() % 2 == 0 else -1.0])
    return true

func _register(node: Node3D, offset: Vector3) -> void:
    node.set_meta("home", node.position)
    node.set_meta("explode", offset)
    _parts.append(node)

func _part(slot: String, mesh: Mesh, color: Color, pos: Vector3, offset: Vector3, parent: Node3D = null) -> MeshInstance3D:
    var mi = _mesh(_drone if parent == null else parent, mesh, color, pos)
    mi.set_meta("slot", slot)
    if parent == null:
        _register(mi, offset)
    return mi

func _build_fallback() -> void:
    var frame = VALIDATOR.get_part(cfg, "frame")
    var prop = VALIDATOR.get_part(cfg, "prop")
    var payload = VALIDATOR.get_part(cfg, "payload")
    var arm = float(frame["arm_length_m"])
    var radius = float(prop["diameter_m"]) * 0.5
    var count: int = VALIDATOR.motor_count(cfg)
    _part("frame", _box(Vector3(0.08, 0.012, 0.08)), Color(0.16, 0.17, 0.2), Vector3.ZERO, Vector3.ZERO)
    _part("esc", _box(Vector3(0.04, 0.006, 0.04)), Color(0.15, 0.55, 0.3), Vector3(0, 0.014, 0), Vector3(0, 0.07, 0))
    _part("fc", _box(Vector3(0.036, 0.006, 0.036)), Color(0.15, 0.35, 0.8), Vector3(0, 0.028, 0), Vector3(0, 0.13, 0))
    var offset: Vector3 = cfg["battery_offset"]
    var batt = _part("battery", _box(Vector3(0.035, 0.03, 0.08)), Color(0.9, 0.65, 0.1), offset + Vector3(0, -0.024, 0), Vector3(0, -0.12, 0))
    batt.name = "BatteryVisual"
    if float(payload["mass_g"]) > 0.0:
        _part("payload", _box(Vector3(0.04, 0.03, 0.04)), Color(0.6, 0.3, 0.7), Vector3(0, -0.06, 0), Vector3(0, -0.2, 0))
    for i in count:
        var a = TAU * (i + 0.5) / count
        var dir = Vector3(sin(a), 0, cos(a))
        var beam = _part("frame", _box(Vector3(0.014, 0.008, arm)), Color(0.22, 0.23, 0.27), dir * arm * 0.5, dir * 0.03)
        beam.rotation.y = a
        _part("motor", _cylinder(0.016, 0.022), Color(0.7, 0.72, 0.76), dir * arm + Vector3(0, 0.015, 0), dir * 0.07 + Vector3(0, 0.05, 0))
        var hub = Node3D.new()
        hub.position = dir * arm + Vector3(0, 0.032, 0)
        _drone.add_child(hub)
        _register(hub, dir * 0.07 + Vector3(0, 0.14, 0))
        var spin = 1.0 if i % 2 == 0 else -1.0
        var color = Color(0.2, 0.75, 1.0) if spin > 0 else Color(1.0, 0.4, 0.3)
        _part("prop", _box(Vector3(radius * 2.0, 0.002, 0.012)), color, Vector3.ZERO, Vector3.ZERO, hub)
        var tag = Label3D.new()
        tag.text = "M%d %s" % [i + 1, "CCW" if spin > 0 else "CW"]
        tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
        tag.pixel_size = 0.0005
        tag.position = Vector3(0, 0.03, 0)
        hub.add_child(tag)
        _props.append([hub, spin])

func _apply_explode(animate: bool = true) -> void:
    for node in _parts:
        var goal: Vector3 = node.get_meta("home")
        if _exploded:
            goal += node.get_meta("explode")
        if animate:
            node.create_tween().tween_property(node, "position", goal, 0.35)
        else:
            node.position = goal

func _toggle_explode() -> void:
    _exploded = not _exploded
    _apply_explode()

func _process(delta: float) -> void:
    if not _spinning:
        return
    for item in _props:
        if is_instance_valid(item[0]):
            item[0].rotate_y(item[1] * delta * 4.0)

func highlight_slot(slot: String) -> void:
    if _builder != null and _builder.has_method("set_part_highlight"):
        _builder.call("set_part_highlight", slot)
        return
    var glow = _material(Color(0.2, 1.0, 0.6, 0.55), 0.0, true)
    glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    for mi in _drone.find_children("*", "MeshInstance3D", true, false):
        mi.material_overlay = glow if mi.get_meta("slot", "") == slot else null

# ---------- UI ----------
func _button(parent: Node, text: String, action: Callable) -> Button:
    var b = Button.new()
    b.text = text
    b.custom_minimum_size = Vector2(0, 38)
    b.pressed.connect(action)
    parent.add_child(b)
    return b

func _side_panel(left_side: bool) -> VBoxContainer:
    var panel = PanelContainer.new()
    _ui.add_child(panel)
    panel.anchor_left = 0.0 if left_side else 1.0
    panel.anchor_right = panel.anchor_left
    panel.anchor_bottom = 1.0
    panel.offset_left = 8.0 if left_side else -268.0
    panel.offset_right = 268.0 if left_side else -8.0
    panel.offset_top = 8.0
    panel.offset_bottom = -64.0
    var scroll = ScrollContainer.new()
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    panel.add_child(scroll)
    var box = VBoxContainer.new()
    box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(box)
    return box

func _build_ui() -> void:
    _ui = CanvasLayer.new()
    _ui.layer = 5
    add_child(_ui)

    var right = _side_panel(false)
    for axis in ["x", "y", "z"]:
        var label = Label.new()
        right.add_child(label)
        var slider = HSlider.new()
        slider.min_value = -0.1
        slider.max_value = 0.1
        slider.step = 0.002
        slider.custom_minimum_size = Vector2(0, 28)
        slider.value_changed.connect(_on_offset_changed.bind(axis))
        slider.drag_ended.connect(func(_changed): _push_state())
        right.add_child(slider)
        _sliders[axis] = slider
        _slider_labels[axis] = label
    _button(right, "Explode View", _toggle_explode)
    _button(right, "Test Bench Spin", func(): _spinning = not _spinning)
    _button(right, "Editor Wiring", func(): _wiring.visible = not _wiring.visible)
    _button(right, "Zoom +", _zoom.bind(0.85))
    _button(right, "Zoom -", _zoom.bind(1.18))
    _button(right, "Save Blueprint", _save)
    _button(right, "Load Blueprint", _open_load)
    _button(right, "Copy JSON", _copy_json)
    _button(right, "Paste JSON", _paste_json)
    _button(right, "Mode Android Simulator", _switch_android)

    var bar = HBoxContainer.new()
    _ui.add_child(bar)
    bar.anchor_left = 0.0
    bar.anchor_right = 1.0
    bar.anchor_top = 1.0
    bar.anchor_bottom = 1.0
    bar.offset_top = -56.0
    bar.offset_bottom = -8.0
    bar.alignment = BoxContainer.ALIGNMENT_CENTER
    var zone = OptionButton.new()
    for z in ZONES:
        zone.add_item(z)
    zone.item_selected.connect(func(i): spawn_zone = ZONES[i])
    bar.add_child(zone)
    _button(bar, "   TERBANG   ", _fly)

    _wiring = WIRING_UI.new()
    _wiring.visible = false
    _ui.add_child(_wiring)
    _wiring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
    _wiring.wiring_changed.connect(_on_wiring_changed)

func _attach_optional() -> void:
    var hud = _spawn_optional(HUD_PATH)
    if hud != null:
        var layer = CanvasLayer.new()
        layer.layer = 4
        add_child(layer)
        layer.add_child(hud)
        if hud.has_signal("slot_selected"):
            hud.connect("slot_selected", highlight_slot)
        if hud.has_signal("fly_requested"):
            hud.connect("fly_requested", _on_hud_fly)
        if hud.has_method("setup"):
            hud.call("setup", self)
    var left = _side_panel(true)
    _status = RichTextLabel.new()
    _status.fit_content = true
    _status.custom_minimum_size = Vector2(230, 0)
    left.add_child(_status)
    if hud != null:
        var holder = left.get_parent().get_parent()
        holder.anchor_bottom = 0.0
        holder.offset_bottom = 190.0
    else:
        for slot in SLOTS:
            _button(left, "Sorot " + slot, highlight_slot.bind(slot))

    var forced = _state != null and _state.get("force_android_ui") == true
    if not OS.has_feature("mobile") and not forced:
        var trust = _spawn_optional(TRUST_PATH)
        if trust != null:
            var top = CanvasLayer.new()
            top.layer = 50
            add_child(top)
            top.add_child(trust)

func _spawn_optional(path: String) -> Node:
    if not ResourceLoader.exists(path):
        return null
    var script = load(path)
    if script == null or not script.can_instantiate():
        return null
    var inst = script.new()
    return inst if inst is Node else null

func _on_hud_fly(zone = "") -> void:
    if zone in ZONES:
        spawn_zone = zone
    _fly()

func _on_offset_changed(value: float, axis: String) -> void:
    var offset: Vector3 = cfg.get("battery_offset", Vector3.ZERO)
    offset[axis] = value
    cfg["battery_offset"] = offset
    var batt = _drone.get_node_or_null("BatteryVisual")
    if batt != null:
        var home = offset + Vector3(0, -0.024, 0)
        batt.set_meta("home", home)
        batt.position = home + (batt.get_meta("explode") if _exploded else Vector3.ZERO)
    _refresh()

func _on_wiring_changed(wiring: Dictionary) -> void:
    cfg["wiring"] = wiring
    _push_state()
    _refresh()

func _refresh() -> void:
    var report = VALIDATOR.validate(cfg)
    var metrics: Dictionary = report["metrics"]
    _com.position = Vector3(0, BASE_Y, 0) + metrics["com_offset"]
    for axis in _slider_labels:
        _slider_labels[axis].text = "Baterai %s: %+.3f m" % [axis.to_upper(), cfg["battery_offset"][axis]]
    if _status == null:
        return
    var lines: Array = ["SIAP TERBANG" if report["can_fly"] else "BELUM LAYAK TERBANG"]
    lines.append("Massa %.0f g | TWR %.2f | Stabilitas %.0f" % [metrics["mass_g"], metrics["twr"], report["score_stability"]])
    for e in report["errors"]:
        lines.append("[ERROR] " + e)
    for w in report["warnings"]:
        lines.append("[!] " + w)
    _status.text = "\n".join(PackedStringArray(lines))

# ---------- Aksi ----------
func _message(text: String) -> void:
    var dialog = AcceptDialog.new()
    dialog.dialog_text = text
    dialog.confirmed.connect(dialog.queue_free)
    dialog.canceled.connect(dialog.queue_free)
    _ui.add_child(dialog)
    dialog.popup_centered()

func _fly() -> void:
    var report = VALIDATOR.validate(cfg)
    if not report["can_fly"]:
        _message("Belum bisa terbang:\n" + "\n".join(PackedStringArray(report["errors"])))
        return
    _push_state()
    if _bus == null:
        _message("EventBus tidak tersedia (mode test mandiri).")
        return
    if _bus.has_signal("flight_spawn_requested"):
        _bus.emit_signal("flight_spawn_requested", cfg.duplicate(true), spawn_zone)
    if _bus.has_method("set_mode"):
        _bus.call("set_mode", "flight")

func _save() -> void:
    var result: Dictionary = _storage.save_blueprint(cfg)
    if result["ok"]:
        cfg["id"] = String(result["path"]).get_file().trim_suffix(".json")
        _message("Tersimpan: " + result["path"])
    else:
        _message("Gagal simpan: " + result["err"])

func _open_load() -> void:
    var files: Array = _storage.list_blueprints()
    if files.is_empty():
        _message("Belum ada blueprint tersimpan.")
        return
    var dialog = ConfirmationDialog.new()
    dialog.title = "Load Blueprint"
    dialog.ok_button_text = "Load"
    var list = ItemList.new()
    list.custom_minimum_size = Vector2(320, 240)
    for f in files:
        list.add_item(f)
    list.select(0)
    dialog.add_child(list)
    dialog.add_button("Hapus", true, "delete")
    dialog.custom_action.connect(_on_delete_blueprint.bind(list))
    dialog.confirmed.connect(_on_load_blueprint.bind(list, dialog))
    dialog.canceled.connect(dialog.queue_free)
    _ui.add_child(dialog)
    dialog.popup_centered()

func _on_delete_blueprint(_action: StringName, list: ItemList) -> void:
    var selected = list.get_selected_items()
    if not selected.is_empty() and _storage.delete_blueprint(list.get_item_text(selected[0])):
        list.remove_item(selected[0])

func _on_load_blueprint(list: ItemList, dialog: ConfirmationDialog) -> void:
    var selected = list.get_selected_items()
    if not selected.is_empty():
        var loaded: Dictionary = _storage.load_blueprint(list.get_item_text(selected[0]))
        if loaded.is_empty():
            _message("File blueprint rusak.")
        else:
            _apply_config(loaded)
            _push_state()
    dialog.queue_free()

func _copy_json() -> void:
    DisplayServer.clipboard_set(_storage.export_config_clipboard(cfg))
    _message("Config JSON disalin ke clipboard.")

func _paste_json() -> void:
    var loaded: Dictionary = _storage.import_config_text(DisplayServer.clipboard_get())
    if loaded.is_empty():
        _message("Clipboard tidak berisi config JSON yang valid.")
        return
    _apply_config(loaded)
    _push_state()

func _switch_android() -> void:
    _push_state()
    if _state != null and "force_android_ui" in _state:
        _state.set("force_android_ui", true)
    if _bus != null and _bus.has_method("set_mode"):
        _bus.call("set_mode", "android")
