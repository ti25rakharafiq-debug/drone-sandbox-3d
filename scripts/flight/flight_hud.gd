class_name FlightHUD
extends CanvasLayer

signal action_requested(action: String)

const Minimap = preload("res://scripts/flight/minimap_widget.gd")


class Horizon extends Control:
    var roll := 0.0
    var pitch := 0.0

    func _draw() -> void:
        var c := size * 0.5
        var col := Color(0.6, 1.0, 0.7, 0.8)
        for offset in [Vector2(14, 0), Vector2(-14, 0), Vector2(0, 14), Vector2(0, -14)]:
            draw_line(c + offset * 0.4, c + offset, col, 1.5)
        var shift := Vector2(0.0, clampf(pitch, -1.0, 1.0) * size.y * 0.3).rotated(roll)
        var along := Vector2.RIGHT.rotated(roll)
        draw_line(c + shift + along * 40.0, c + shift + along * 140.0, col, 1.0)
        draw_line(c + shift - along * 40.0, c + shift - along * 140.0, col, 1.0)


class Grain extends Control:
    var strength := 0.0

    func _draw() -> void:
        if strength <= 0.0:
            return
        for i in int(strength * 90.0):
            var y := randf() * size.y
            var x := randf() * size.x
            var shade := randf()
            draw_line(Vector2(x, y), Vector2(x + randf_range(10.0, 160.0), y),
                Color(shade, shade, shade, 0.35 * strength), randf_range(1.0, 2.0))


var _horizon: Horizon
var _grain: Grain
var _left: Label
var _right: Label
var _pairing: Label
var _feed: Label
var _minimap: Control
var _feed_time := 0.0


func _ready() -> void:
    var root := Control.new()
    root.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(root)
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

    _grain = Grain.new()
    _horizon = Horizon.new()
    for layer_node in [_grain, _horizon]:
        layer_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
        root.add_child(layer_node)
        layer_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

    _left = _label(root, 14)
    _left.position = Vector2(12, 10)

    _right = _label(root, 14)
    _right.anchor_left = 1.0
    _right.anchor_right = 1.0
    _right.offset_left = -300.0
    _right.offset_right = -12.0
    _right.offset_top = 10.0
    _right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

    _feed = _label(root, 20)
    _feed.anchor_right = 1.0
    _feed.anchor_top = 0.3
    _feed.anchor_bottom = 0.3
    _feed.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

    var box := VBoxContainer.new()
    box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    box.anchor_top = 1.0
    box.anchor_bottom = 1.0
    box.offset_left = 12.0
    box.offset_top = -330.0
    box.offset_bottom = -10.0
    box.alignment = BoxContainer.ALIGNMENT_END
    root.add_child(box)

    _pairing = _label(box, 16)
    _minimap = Minimap.new()
    _minimap.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    box.add_child(_minimap)
    var help := _label(box, 11)
    help.text = "WASD gerak | Q/E yaw | Shift/Space naik | Ctrl turun | Z arm\n1/2/3 mode | F/klik serang | C kamera | R respawn | H RTH | T reset | Tab rakit"

    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    box.add_child(row)
    for item in [["Rakit", "return_to_workbench"], ["Respawn", "respawn"],
            ["Reset Dunia", "world_reset"], ["Ganti Zona", "next_zone"], ["Mute", "mute"]]:
        var button := Button.new()
        button.text = item[0]
        button.focus_mode = Control.FOCUS_NONE
        button.pressed.connect(action_requested.emit.bind(item[1]))
        row.add_child(button)


func _label(parent: Node, font_size: int) -> Label:
    var label := Label.new()
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.add_theme_font_size_override("font_size", font_size)
    label.add_theme_color_override("font_color", Color(0.9, 1.0, 0.92))
    label.add_theme_color_override("font_outline_color", Color.BLACK)
    label.add_theme_constant_override("outline_size", 4)
    parent.add_child(label)
    return label


func set_zones(zones: Dictionary) -> void:
    _minimap.zones = zones


func notify_event(message: String) -> void:
    _feed.text = message
    _feed_time = 2.5


func _process(delta: float) -> void:
    _feed_time = maxf(_feed_time - delta, 0.0)
    _feed.modulate.a = minf(_feed_time, 1.0)


func _num(value: Variant, format: String) -> String:
    if value is float or value is int:
        return format % value
    return "--"


func update_hud(d: Dictionary) -> void:
    var armed: bool = d.get("armed", false)
    _left.text = "BATT %s  %s  %s\nESC %s\nINTEGRITY %s\nPAYLOAD %s\n%s | %s | %s%s\n%s" % [
        _num(d.get("voltage"), "%.1fV"), _num(d.get("percent"), "%d%%"),
        _num(d.get("current"), "%.1fA"), _num(d.get("esc_temp"), "%d C"),
        _num(d.get("integrity"), "%d%%"), _num(d.get("ammo"), "%d"),
        "ARMED" if armed else "DISARMED", d.get("mode", "ANGLE"), d.get("camera", ""),
        " | RTH" if d.get("rth", false) else "", d.get("source_text", "KEYBOARD")]
    var stats: Dictionary = d.get("stats", {})
    _right.text = "ALT %.1f m\nSPD %.0f km/h\nHOME %.0f m\n\nTank %d\nKendaraan %d\nGedung %d\nNPC %d" % [
        d.get("altitude", 0.0), d.get("speed_kmh", 0.0), d.get("home_distance", 0.0),
        stats.get("tank", 0), stats.get("kendaraan", 0), stats.get("gedung", 0), stats.get("npc", 0)]
    var pairing: String = d.get("pairing_id", "")
    _pairing.visible = not d.get("connected", false) and pairing != ""
    _pairing.text = "Pairing ID: %s" % pairing
    _horizon.roll = d.get("roll_rad", 0.0)
    _horizon.pitch = d.get("pitch_rad", 0.0)
    _horizon.queue_redraw()
    var range_m: float = maxf(d.get("range_m", 500.0), 1.0)
    var ratio: float = d.get("home_distance", 0.0) / range_m
    var noisy: bool = d.get("analog", false) and d.get("camera", "") == "FPV" and ratio > 0.7
    _grain.strength = clampf((ratio - 0.7) / 0.3, 0.15, 1.0) if noisy else 0.0
    _grain.queue_redraw()
    _minimap.set_state(d.get("position", Vector3.ZERO), d.get("forward", Vector3.FORWARD),
        d.get("home", Vector3.ZERO))
