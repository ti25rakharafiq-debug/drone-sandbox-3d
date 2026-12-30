class_name FlightHUD
extends CanvasLayer

signal action_requested(action: String)

const Minimap = preload("res://scripts/flight/minimap_widget.gd")

const COLOR_OK := Color(0.08, 0.55, 0.2, 0.92)
const COLOR_BAD := Color(0.75, 0.1, 0.1, 0.92)
const COLOR_WARN := Color(0.95, 0.75, 0.1, 0.92)
const HELP_TEXT := "WASD gerak | Q/E yaw | Shift/Space naik | Ctrl turun | Z arm\n1/2/3 mode | F/B/G ledakkan | C kamera | R respawn | H RTH | T reset | Tab/Esc rakit"


class Horizon extends Control:
    var roll := 0.0
    var pitch := 0.0

    func _draw() -> void:
        var c := size * 0.5
        var col := Color(0.75, 1.0, 0.85, 0.55)
        for offset in [Vector2(10, 0), Vector2(-10, 0), Vector2(0, 10), Vector2(0, -10)]:
            draw_line(c + offset * 0.4, c + offset, col, 1.5, true)
        var shift := Vector2(0.0, clampf(pitch, -1.0, 1.0) * size.y * 0.3).rotated(roll)
        var along := Vector2.RIGHT.rotated(roll)
        var down := along.orthogonal() * -1.0
        var faint := Color(col.r, col.g, col.b, 0.32)
        for side in [-1.0, 1.0]:
            var inner: Vector2 = c + shift + along * (34.0 * side)
            var outer: Vector2 = c + shift + along * (62.0 * side)
            draw_line(inner, outer, faint, 1.0, true)
            draw_line(outer, outer + down * 4.0, faint, 1.0, true)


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


class ThrottleBar extends Control:
    var value := 0.0

    func _init() -> void:
        custom_minimum_size = Vector2(220, 22)
        mouse_filter = Control.MOUSE_FILTER_IGNORE

    func set_value(v: float) -> void:
        v = clampf(v, 0.0, 1.0)
        if is_equal_approx(v, value):
            return
        value = v
        queue_redraw()

    func _draw() -> void:
        draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.65))
        var fill := Color(0.2, 0.8, 0.35, 0.95) if value < 0.75 else Color(0.95, 0.55, 0.1, 0.95)
        draw_rect(Rect2(Vector2.ZERO, Vector2(size.x * value, size.y)), fill)
        # Garis batas 12% (throttle aman untuk ARM).
        draw_line(Vector2(size.x * 0.12, 0.0), Vector2(size.x * 0.12, size.y), Color.YELLOW, 2.0)
        draw_rect(Rect2(Vector2.ZERO, size), Color(0.8, 1.0, 0.85, 0.9), false, 1.0)
        var text := "THR %d%%" % roundi(value * 100.0)
        var font: Font = ThemeDB.fallback_font
        var at := Vector2(0.0, size.y - 6.0)
        draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 14, 4, Color.BLACK)
        draw_string(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 14, Color.WHITE)


var _horizon: Horizon
var _grain: Grain
var _left: Label
var _right: Label
var _pairing: Label
var _feed: Label
var _minimap: Control
var _feed_time := 0.0

var _arm_label: Label
var _arm_style: StyleBoxFlat
var _reason: Label
var _throttle_bar: ThrottleBar
var _source_label: Label
var _source_style: StyleBoxFlat
var _mute_button: Button
var _armed_state := -1
var _last_draw_ms := -1000

const HUD_INTERVAL_MS := 166
const ANGLE_EPSILON := 0.003
const BANNER_SEC := 3.5

var _banner: PanelContainer
var _banner_label: Label
var _banner_time := 0.0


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

    var top := VBoxContainer.new()
    top.mouse_filter = Control.MOUSE_FILTER_IGNORE
    top.position = Vector2(12, 10)
    top.add_theme_constant_override("separation", 4)
    root.add_child(top)

    _arm_style = _style(COLOR_BAD)
    _arm_label = _badge(top, 24, _arm_style)
    _arm_label.text = "DISARMED"
    _reason = _label(top, 15)
    _reason.add_theme_color_override("font_color", Color(1.0, 0.9, 0.2))
    _reason.visible = false
    _throttle_bar = ThrottleBar.new()
    _throttle_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    top.add_child(_throttle_bar)
    _source_style = _style(COLOR_WARN)
    _source_label = _badge(top, 13, _source_style)
    _source_label.text = "KEYBOARD ONLY"
    _left = _label(top, 14)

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

    var banner_row := CenterContainer.new()
    banner_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    banner_row.anchor_right = 1.0
    banner_row.anchor_top = 0.17
    banner_row.anchor_bottom = 0.17
    root.add_child(banner_row)
    var banner_style := _style(Color(0.12, 0.03, 0.02, 0.82))
    banner_style.border_color = Color(1.0, 0.55, 0.15, 0.95)
    banner_style.set_border_width_all(2)
    _banner_label = _badge(banner_row, 20, banner_style)
    _banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _banner = _banner_label.get_parent() as PanelContainer
    _banner.visible = false

    var box := VBoxContainer.new()
    box.mouse_filter = Control.MOUSE_FILTER_IGNORE
    box.anchor_top = 1.0
    box.anchor_bottom = 1.0
    box.offset_left = 12.0
    box.offset_top = -300.0
    box.offset_bottom = -10.0
    box.alignment = BoxContainer.ALIGNMENT_END
    root.add_child(box)

    _pairing = _label(box, 16)
    _minimap = Minimap.new()
    _minimap.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    box.add_child(_minimap)
    var help := _label(box, 11)
    help.text = HELP_TEXT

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
        if item[1] == "mute":
            _mute_button = button


func _label(parent: Node, font_size: int) -> Label:
    var label := Label.new()
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.add_theme_font_size_override("font_size", font_size)
    label.add_theme_color_override("font_color", Color(0.9, 1.0, 0.92))
    label.add_theme_color_override("font_outline_color", Color.BLACK)
    label.add_theme_constant_override("outline_size", 5)
    parent.add_child(label)
    return label


func _style(color: Color) -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = color
    style.set_corner_radius_all(5)
    style.content_margin_left = 10.0
    style.content_margin_right = 10.0
    style.content_margin_top = 2.0
    style.content_margin_bottom = 2.0
    return style


func _badge(parent: Node, font_size: int, style: StyleBoxFlat) -> Label:
    var panel := PanelContainer.new()
    panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    panel.add_theme_stylebox_override("panel", style)
    parent.add_child(panel)
    return _label(panel, font_size)


func set_zones(zones: Dictionary) -> void:
    _minimap.zones = zones
    _minimap.queue_redraw()


func set_tanks(positions: PackedVector3Array) -> void:
    _minimap.set_tanks(positions)


func _set_text(label: Label, text: String) -> void:
    if label.text != text:
        label.text = text


func _set_bg(style: StyleBoxFlat, color: Color) -> void:
    if style.bg_color != color:
        style.bg_color = color


func notify_event(message: String) -> void:
    _feed.text = message
    _feed_time = 2.5


func flash_explosion(world_pos: Vector3) -> void:
    _minimap.add_blast(world_pos)


func show_blast_result(cause: String, result: Dictionary) -> void:
    var parts := PackedStringArray()
    for item in [["vehicles", "Mobil"], ["tanks", "Tank"], ["npcs", "NPC"],
            ["animals", "Hewan"], ["buildings", "Gedung"]]:
        var count := _count(result.get(item[0]))
        if count > 0:
            parts.append("%s %d" % [item[1], count])
    # Nama kunci bisa berbeda antar modul; ambil yang terbesar agar tidak terhitung ganda.
    for item in [[["aircraft", "jets"], "Pesawat Tempur"],
            [["boats", "boat", "watercraft"], "Perahu/Kapal"]]:
        var total := 0
        for key in item[0]:
            total = maxi(total, _count(result.get(key)))
        if total > 0:
            parts.append("%s %d" % [item[1], total])
    if parts.is_empty():
        var hits := _count(result.get("hits"))
        parts.append("Kena %d target" % hits if hits > 0 else "Tidak ada target kena")
    var title := "TABRAKAN MELEDAK" if cause == "collision" else "SELF-DESTRUCT"
    _banner_label.text = "%s\n%s\nTekan Respawn" % [title, "  |  ".join(parts)]
    _banner_time = BANNER_SEC
    _banner.modulate.a = 1.0
    _banner.visible = true


func _count(value: Variant) -> int:
    if value is int or value is float:
        return int(value)
    if value is Array:
        return value.size()
    return 0


func _process(delta: float) -> void:
    if _banner_time > 0.0:
        _banner_time = maxf(_banner_time - delta, 0.0)
        _banner.modulate.a = minf(_banner_time * 2.0, 1.0)
        _banner.visible = _banner_time > 0.0
    _feed_time = maxf(_feed_time - delta, 0.0)
    _feed.modulate.a = minf(_feed_time, 1.0)
    var muted := AudioServer.is_bus_mute(0)
    var mute_text := "Unmute" if muted else "Mute"
    if _mute_button.text != mute_text:
        _mute_button.text = mute_text


func _num(value: Variant, format: String) -> String:
    if value is float or value is int:
        return format % value
    return "--"


# Ambil referensi dari FlightWorldMain tanpa bergantung pada file akun lain.
func _parent_ref(prop: String) -> Variant:
    var world: Node = get_parent()
    if world == null or not (prop in world):
        return null
    var value: Variant = world.get(prop)
    if typeof(value) == TYPE_OBJECT and not is_instance_valid(value):
        return null
    return value


# Status ARM asli dari FC/drone; null kalau tidak bisa diketahui.
func _actual_armed() -> Variant:
    for target in [_parent_ref("_fc"), _parent_ref("_drone")]:
        if target == null:
            continue
        if target.has_method("is_armed"):
            var result: Variant = target.call("is_armed")
            if result is bool:
                return result
        if "armed" in target:
            var flag: Variant = target.get("armed")
            if flag is bool:
                return flag
    return null


func _block_reason(d: Dictionary) -> String:
    var reason: Variant = d.get("arm_block_reason")
    if not (reason is String) or reason == "":
        var fc: Variant = _parent_ref("_fc")
        if fc != null and fc.has_method("get_arm_block_reason"):
            reason = fc.call("get_arm_block_reason")
    if reason is String:
        return reason
    return ""


func _throttle_value(d: Dictionary, android: bool) -> float:
    var value: Variant = d.get("throttle")
    if value == null:
        if android:
            var net: Variant = _parent_ref("_net_input")
            if net is Dictionary:
                value = net.get("throttle")
        else:
            var keyboard: Variant = _parent_ref("_keyboard")
            if keyboard != null and "throttle" in keyboard:
                value = keyboard.get("throttle")
    if value is float or value is int:
        return float(value)
    return 0.0


func _is_android_connected(d: Dictionary) -> bool:
    if d.get("connected", false):
        return true
    var state := get_node_or_null("/root/GameState")
    if state != null and "android_connected" in state:
        return bool(state.get("android_connected"))
    return false


func _update_status(d: Dictionary) -> void:
    var reason := _block_reason(d)
    var actual: Variant = _actual_armed()
    var armed := false
    if actual is bool:
        armed = actual
    else:
        armed = bool(d.get("armed", false)) and reason == ""

    _set_text(_arm_label, "ARMED" if armed else "DISARMED")
    _set_bg(_arm_style, COLOR_OK if armed else COLOR_BAD)
    _reason.visible = not armed and reason != ""
    _set_text(_reason, "! %s" % reason)

    var source_text := str(d.get("source_text", "KEYBOARD"))
    var android_input := source_text.begins_with("ANDROID")
    _throttle_bar.set_value(_throttle_value(d, android_input))

    var linked := _is_android_connected(d)
    _set_text(_source_label, "ANDROID TERHUBUNG" if linked else "KEYBOARD ONLY")
    _set_bg(_source_style, COLOR_OK if linked else COLOR_WARN)

    var next_state := 1 if armed else 0
    if next_state != _armed_state:
        _armed_state = next_state
        get_tree().call_group("procedural_audio", "set_armed", armed)


func update_hud(d: Dictionary) -> void:
    var now := Time.get_ticks_msec()
    if now - _last_draw_ms < HUD_INTERVAL_MS:
        return
    _last_draw_ms = now
    _update_status(d)
    var left_text := "BATT %s  %s  %s\nESC %s\nINTEGRITY %s\nPAYLOAD %s\n%s | %s%s\nINPUT %s" % [
        _num(d.get("voltage"), "%.1fV"), _num(d.get("percent"), "%d%%"),
        _num(d.get("current"), "%.1fA"), _num(d.get("esc_temp"), "%d C"),
        _num(d.get("integrity"), "%d%%"), _num(d.get("ammo"), "%d"),
        d.get("mode", "ANGLE"), d.get("camera", ""),
        " | RTH" if d.get("rth", false) else "", d.get("source_text", "KEYBOARD")]
    _set_text(_left, left_text)
    var stats: Dictionary = d.get("stats", {})
    var right_text := "ALT %.1f m\nSPD %.0f km/h\nHOME %.1f m\n\nTank %d\nKendaraan %d\nGedung %d\nNPC %d" % [
        d.get("altitude", 0.0), d.get("speed_kmh", 0.0), d.get("home_distance", 0.0),
        stats.get("tank", 0), stats.get("kendaraan", 0), stats.get("gedung", 0), stats.get("npc", 0)]
    if d.has("draw_calls"):
        right_text += "\n\nDRAW %s" % _num(d.get("draw_calls"), "%d")
    if d.has("primitives"):
        right_text += "\nPRIM %s" % _num(d.get("primitives"), "%d")
    if d.has("vram_mb"):
        right_text += "\nVRAM %s" % _num(d.get("vram_mb"), "%.0f MB")
    _set_text(_right, right_text)
    var pairing: String = d.get("pairing_id", "")
    _pairing.visible = not d.get("connected", false) and pairing != ""
    _set_text(_pairing, "Pairing ID: %s" % pairing)
    var roll: float = d.get("roll_rad", 0.0)
    var pitch: float = d.get("pitch_rad", 0.0)
    if absf(wrapf(roll - _horizon.roll, -PI, PI)) > ANGLE_EPSILON \
            or absf(pitch - _horizon.pitch) > ANGLE_EPSILON:
        _horizon.roll = roll
        _horizon.pitch = pitch
        _horizon.queue_redraw()
    var range_m: float = maxf(d.get("range_m", 500.0), 1.0)
    var ratio: float = d.get("home_distance", 0.0) / range_m
    var noisy: bool = d.get("analog", false) and d.get("camera", "") == "FPV" and ratio > 0.7
    var strength := clampf((ratio - 0.7) / 0.3, 0.15, 1.0) if noisy else 0.0
    if absf(strength - _grain.strength) > 0.02 or (strength == 0.0 and _grain.strength > 0.0):
        _grain.strength = strength
        _grain.queue_redraw()
    _minimap.set_state(d.get("position", Vector3.ZERO), d.get("forward", Vector3.FORWARD),
        d.get("home", Vector3.ZERO))
